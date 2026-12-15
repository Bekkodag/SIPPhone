/*
 * SIP-phone — a macOS/iOS SIP softphone, © 2026 Bek (github.com/Bekkodag).
 * Based on MicroSIP 3.23.5, Copyright (C) 2011-2026 MicroSIP — original design and logic
 * Copyright (C) 2026 Bek (github.com/Bekkodag) — this program
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version. See COPYING.
 *
 * Port notes (MicroSIP → SIPPhone):
 *   CmainDlg::PJCreateRaw()       → -startWithConfig:
 *   CmainDlg::PJAccountConfig()   → -buildAccountConfig:
 *   CmainDlg::PJAccountAddRaw()   → -addOrUpdateAccount:key:error:
 *   CmainDlg::PJAudioCodecs()     → -applyAudioCodecOrder:
 *   static on_* callbacks         → static sp_on_* callbacks below
 *   PostMessage(UM_ON_...)        → dispatch_async(main) to the delegate
 */

#import "SPSipEngine.h"
#include <pjsua.h>
#include <pjsip.h>
#include <pjsip_simple.h>

#define THIS_FILE "SPSipEngine.m"

static NSString *const SPErrorDomain = @"SPSipEngine";

#pragma mark - Small helpers

static inline NSString *sp_nsstr(const pj_str_t *s) {
    if (!s || !s->ptr || s->slen <= 0) return @"";
    NSString *r = [[NSString alloc] initWithBytes:s->ptr length:(NSUInteger)s->slen encoding:NSUTF8StringEncoding];
    return r ?: @"";
}

static NSError *sp_error(pj_status_t status, NSString *what) {
    char buf[PJ_ERR_MSG_SIZE];
    pj_strerror(status, buf, sizeof(buf));
    NSString *msg = [NSString stringWithFormat:@"%@: %s", what, buf];
    return [NSError errorWithDomain:SPErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey: msg}];
}

/// Every thread that calls into PJSIP must be registered once.
static void sp_register_thread(void) {
    static __thread pj_thread_desc desc;
    static __thread pj_thread_t *thread = NULL;
    if (!pj_thread_is_registered()) {
        pj_bzero(desc, sizeof(desc));
        pj_thread_register("sp-ext", desc, &thread);
    }
}

/// Parses `"Name" <sip:number@host>` into its parts (MicroSIP: ParseSIPURI in global.cpp).
static void sp_parse_uri(NSString *uri, NSString **name, NSString **number) {
    NSString *n = @"", *num = @"";
    NSString *s = [uri stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSRange lt = [s rangeOfString:@"<"];
    if (lt.location != NSNotFound) {
        n = [[s substringToIndex:lt.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        n = [n stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\""]];
        s = [s substringFromIndex:lt.location + 1];
        NSRange gt = [s rangeOfString:@">"];
        if (gt.location != NSNotFound) s = [s substringToIndex:gt.location];
    }
    for (NSString *scheme in @[@"sips:", @"sip:", @"tel:"]) {
        if ([s.lowercaseString hasPrefix:scheme]) { s = [s substringFromIndex:scheme.length]; break; }
    }
    NSRange semi = [s rangeOfString:@";"];
    if (semi.location != NSNotFound) s = [s substringToIndex:semi.location];
    NSRange at = [s rangeOfString:@"@"];
    num = at.location != NSNotFound ? [s substringToIndex:at.location] : s;
    num = [num stringByRemovingPercentEncoding] ?: num;
    if (name) *name = n;
    if (number) *number = num;
}

#pragma mark - Model objects

@implementation SPEngineConfig
- (instancetype)init {
    if ((self = [super init])) {
        _videoEnabled = YES;
        _videoBitrateKbps = 1536;
        _videoHeight = 720;
        _userAgent = @"SIPPhone/1.0";
        _stunServers = @[];
        _nameservers = @[];
        _audioCodecs = @[];
        _vad = NO;
        _echoCanceller = YES;
        _rport = YES;
        _logLevel = 3;
    }
    return self;
}
@end

@implementation SPAccountConfig
- (instancetype)init {
    if ((self = [super init])) {
        _displayName = @""; _username = @""; _domain = @""; _server = @""; _proxy = @"";
        _authID = @""; _password = @""; _transport = @"udp"; _srtp = @""; _publicAddr = @"";
        _registerRefresh = 300; _keepAlive = 15; _allowRewrite = YES;
        _registerContactURIParams = @""; _registerHeaders = @{};
    }
    return self;
}
@end

@implementation SPCallInfo
- (instancetype)init {
    if ((self = [super init])) {
        _sipCallId = @""; _accountKey = @""; _remoteURI = @""; _remoteName = @""; _remoteNumber = @"";
        _stateText = @""; _lastStatusText = @""; _codec = @""; _headers = @{};
        _callId = -1;
    }
    return self;
}
- (NSString *)description {
    return [NSString stringWithFormat:@"<SPCallInfo %ld %@ state=%ld media=%ld>", (long)_callId, _remoteURI, (long)_state, (long)_mediaState];
}
@end

@implementation SPCodecInfo
@end

#pragma mark - Engine

@interface SPSipEngine ()
@property (nonatomic) pjsua_acc_id localAccountId;
@property (nonatomic) NSInteger currentCapDev;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *accIds;          // key -> pjsua_acc_id
@property (nonatomic, strong) NSMutableDictionary<NSString *, SPAccountConfig *> *accConfigs;
@property (nonatomic) pjsua_transport_id transportUDP;
@property (nonatomic) pjsua_transport_id transportTCP;
@property (nonatomic) pjsua_transport_id transportTLS;
@property (nonatomic, strong) SPEngineConfig *config;
@property (nonatomic, strong) NSMutableArray<NSString *> *retained; // keeps C strings alive for pjsua configs
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSNumber *> *recorders;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSNumber *> *buddies;
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *incomingHeaders;
@end

static SPSipEngine *gEngine = nil;

static void sp_notify(void (^block)(id<SPSipEngineDelegate> d)) {
    dispatch_async(dispatch_get_main_queue(), ^{
        id<SPSipEngineDelegate> d = gEngine.delegate;
        if (d) block(d);
    });
}

static SPCallState sp_map_state(pjsip_inv_state s) {
    switch (s) {
        case PJSIP_INV_STATE_NULL: return SPCallStateNull;
        case PJSIP_INV_STATE_CALLING: return SPCallStateCalling;
        case PJSIP_INV_STATE_INCOMING: return SPCallStateIncoming;
        case PJSIP_INV_STATE_EARLY: return SPCallStateEarly;
        case PJSIP_INV_STATE_CONNECTING: return SPCallStateConnecting;
        case PJSIP_INV_STATE_CONFIRMED: return SPCallStateConfirmed;
        case PJSIP_INV_STATE_DISCONNECTED: return SPCallStateDisconnected;
    }
    return SPCallStateNull;
}

static SPMediaState sp_map_media(pjsua_call_media_status s) {
    switch (s) {
        case PJSUA_CALL_MEDIA_NONE: return SPMediaStateNone;
        case PJSUA_CALL_MEDIA_ACTIVE: return SPMediaStateActive;
        case PJSUA_CALL_MEDIA_LOCAL_HOLD: return SPMediaStateLocalHold;
        case PJSUA_CALL_MEDIA_REMOTE_HOLD: return SPMediaStateRemoteHold;
        case PJSUA_CALL_MEDIA_ERROR: return SPMediaStateError;
    }
    return SPMediaStateNone;
}

/// Native view of a PJSIP video window (MTKView; on macOS PJSIP may hand back its NSWindow).
static id sp_window_view(pjsua_vid_win_id wid, CGSize *size) {
    if (wid == PJSUA_INVALID_ID) return nil;
    pjsua_vid_win_info wi;
    if (pjsua_vid_win_get_info(wid, &wi) != PJ_SUCCESS || !wi.hwnd.info.window) return nil;
    if (size) *size = CGSizeMake(wi.size.w, wi.size.h);
    return (__bridge id)wi.hwnd.info.window;
}

static NSString *sp_key_for_acc(pjsua_acc_id acc) {
    __block NSString *key = @"";
    @synchronized (gEngine) {
        [gEngine.accIds enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSNumber *v, BOOL *stop) {
            if (v.intValue == acc) { key = k; *stop = YES; }
        }];
    }
    return key;
}

static SPCallInfo *sp_call_info(pjsua_call_id call_id) {
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) return nil;
    SPCallInfo *info = [SPCallInfo new];
    info.callId = call_id;
    info.accountKey = sp_key_for_acc(ci.acc_id);
    info.sipCallId = sp_nsstr(&ci.call_id);
    info.remoteURI = sp_nsstr(&ci.remote_info);
    NSString *name = nil, *number = nil;
    sp_parse_uri(info.remoteURI, &name, &number);
    info.remoteName = name ?: @"";
    info.remoteNumber = number ?: @"";
    info.state = sp_map_state(ci.state);
    info.stateText = sp_nsstr(&ci.state_text);
    info.lastStatusCode = ci.last_status;
    info.lastStatusText = sp_nsstr(&ci.last_status_text);
    info.mediaState = sp_map_media(ci.media_status);
    info.incoming = (ci.role == PJSIP_ROLE_UAS);
    info.connectDuration = ci.connect_duration.sec + ci.connect_duration.msec / 1000.0;
    info.remoteOfferedVideo = ci.rem_vid_cnt > 0;
    for (unsigned i = 0; i < ci.media_cnt; i++) {
        if (ci.media[i].type == PJMEDIA_TYPE_VIDEO && ci.media[i].stream.vid.win_in != PJSUA_INVALID_ID) {
            CGSize sz = CGSizeZero;
            info.remoteVideoView = sp_window_view(ci.media[i].stream.vid.win_in, &sz);
            info.remoteVideoSize = sz;
            break;
        }
    }
    for (unsigned i = 0; i < ci.media_cnt; i++) {
        if (ci.media[i].type != PJMEDIA_TYPE_VIDEO || ci.media[i].status == PJSUA_CALL_MEDIA_NONE) continue;
        if (ci.media[i].dir & PJMEDIA_DIR_DECODING) info.hasVideo = YES;
        if ((ci.media[i].dir & PJMEDIA_DIR_ENCODING) && pjsua_call_vid_stream_is_running(call_id, (int)i, PJMEDIA_DIR_ENCODING))
            info.videoTransmitting = YES;
    }

    for (unsigned i = 0; i < ci.media_cnt; i++) {
        if (ci.media[i].type != PJMEDIA_TYPE_AUDIO) continue;
        pjmedia_transport_info ti;
        pjmedia_transport_info_init(&ti);
        if (pjsua_call_get_med_transport_info(call_id, ci.media[i].index, &ti) == PJ_SUCCESS) {
            for (unsigned j = 0; j < ti.specific_info_cnt; j++) {
                if (ti.spc_info[j].type == PJMEDIA_TRANSPORT_TYPE_SRTP) {
                    pjmedia_srtp_info *srtp = (pjmedia_srtp_info *)ti.spc_info[j].buffer;
                    if (srtp->active) info.secureMedia = YES;
                }
            }
        }
        pjsua_stream_info si;
        if (pjsua_call_get_stream_info(call_id, ci.media[i].index, &si) == PJ_SUCCESS && si.type == PJMEDIA_TYPE_AUDIO) {
            info.codec = [NSString stringWithFormat:@"%@/%u", sp_nsstr(&si.info.aud.fmt.encoding_name), si.info.aud.fmt.clock_rate];
        }
        break;
    }
    NSDictionary *hdrs;
    @synchronized (gEngine) { hdrs = gEngine.incomingHeaders[@(call_id)]; }
    if (hdrs) info.headers = hdrs;
    return info;
}

#pragma mark PJSUA callbacks (run on PJSIP worker threads)

static void sp_on_reg_state2(pjsua_acc_id acc_id, pjsua_reg_info *info) {
    pjsua_acc_info ai;
    if (pjsua_acc_get_info(acc_id, &ai) != PJ_SUCCESS) return;
    SPRegistrationState st;
    NSInteger code = ai.status;
    if (code / 100 == 2) {
        st = ai.expires > 0 ? SPRegistrationStateRegistered : SPRegistrationStateUnregistered;
    } else if (code == 0 || code / 100 == 1) {
        st = SPRegistrationStateRegistering;
    } else {
        st = SPRegistrationStateFailed;
    }
    NSString *reason = sp_nsstr(&ai.status_text);
    NSString *key = sp_key_for_acc(acc_id);
    if (!key.length) return; // local account never registers
    dispatch_async(dispatch_get_main_queue(), ^{
        [gEngine.delegate sipEngine:gEngine registrationChanged:st account:key code:code reason:reason];
    });
}

static void sp_on_reg_started2(pjsua_acc_id acc_id, pjsua_reg_info *info) {
    // Re-registrations are silent: the state only changes when the result arrives.
    (void)acc_id; (void)info;
}

static void sp_on_incoming_call(pjsua_acc_id acc_id, pjsua_call_id call_id, pjsip_rx_data *rdata) {
    // Collect custom headers (X-*) so the app can correlate with a VoIP push.
    NSMutableDictionary *hdrs = [NSMutableDictionary dictionary];
    if (rdata && rdata->msg_info.msg) {
        pjsip_hdr *h = rdata->msg_info.msg->hdr.next;
        while (h != &rdata->msg_info.msg->hdr) {
            NSString *hname = sp_nsstr(&h->name);
            if ([hname.lowercaseString hasPrefix:@"x-"] && h->type == PJSIP_H_OTHER) {
                pjsip_generic_string_hdr *gh = (pjsip_generic_string_hdr *)h;
                hdrs[hname] = sp_nsstr(&gh->hvalue);
            }
            h = h->next;
        }
    }
    @synchronized (gEngine) { gEngine.incomingHeaders[@(call_id)] = hdrs; }
    // MicroSIP sends 180 Ringing from onIncomingCall; do it here immediately.
    pjsua_call_answer(call_id, 180, NULL, NULL);
    SPCallInfo *info = sp_call_info(call_id);
    if (!info) return;
    info.headers = hdrs;
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:incomingCall:)]) [d sipEngine:gEngine incomingCall:info];
    });
}

static void sp_on_call_state(pjsua_call_id call_id, pjsip_event *e) {
    SPCallInfo *info = sp_call_info(call_id);
    if (!info) return;
    if (info.state == SPCallStateDisconnected) {
        @synchronized (gEngine) {
            NSNumber *rec = gEngine.recorders[@(call_id)];
            if (rec) {
                pjsua_recorder_destroy(rec.intValue);
                [gEngine.recorders removeObjectForKey:@(call_id)];
            }
            [gEngine.incomingHeaders removeObjectForKey:@(call_id)];
        }
    }
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:callChanged:)]) [d sipEngine:gEngine callChanged:info];
    });
}

/// MicroSIP: on_call_media_state → connects the call's conference slot to the sound device.
static void sp_on_call_media_state(pjsua_call_id call_id) {
    pjsua_call_info ci;
    if (pjsua_call_get_info(call_id, &ci) != PJ_SUCCESS) return;
    for (unsigned i = 0; i < ci.media_cnt; i++) {
        if (ci.media[i].type != PJMEDIA_TYPE_AUDIO) continue;
        pjsua_call_media_status st = ci.media[i].status;
        pjsua_conf_port_id slot = ci.media[i].stream.aud.conf_slot;
        if ((st == PJSUA_CALL_MEDIA_ACTIVE || st == PJSUA_CALL_MEDIA_REMOTE_HOLD) && slot != PJSUA_INVALID_ID) {
            pjsua_conf_connect(slot, 0);
            pjsua_conf_connect(0, slot);
            NSNumber *rec;
            @synchronized (gEngine) { rec = gEngine.recorders[@(call_id)]; }
            if (rec) {
                pjsua_conf_port_id rp = pjsua_recorder_get_conf_port(rec.intValue);
                pjsua_conf_connect(slot, rp);
                pjsua_conf_connect(0, rp);
            }
        }
    }
    SPCallInfo *info = sp_call_info(call_id);
    if (!info) return;
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:mediaChanged:)]) [d sipEngine:gEngine mediaChanged:info];
        if ([d respondsToSelector:@selector(sipEngine:videoChanged:)]) [d sipEngine:gEngine videoChanged:info];
    });
}

/// Video renderer size changes etc. (MicroSIP: on_call_media_event).
static void sp_on_call_media_event(pjsua_call_id call_id, unsigned med_idx, pjmedia_event *event) {
    if (event->type != PJMEDIA_EVENT_FMT_CHANGED && event->type != PJMEDIA_EVENT_KEYFRAME_MISSING) return;
    if (event->type == PJMEDIA_EVENT_KEYFRAME_MISSING) {
        pjsua_call_vid_strm_op_param p;
        pjsua_call_vid_strm_op_param_default(&p);
        p.med_idx = (int)med_idx;
        pjsua_call_set_vid_strm(call_id, PJSUA_CALL_VID_STRM_SEND_KEYFRAME, &p);
        return;
    }
    SPCallInfo *info = sp_call_info(call_id);
    if (!info) return;
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:videoChanged:)]) [d sipEngine:gEngine videoChanged:info];
    });
}

static void sp_on_pager2(pjsua_call_id call_id, const pj_str_t *from, const pj_str_t *to, const pj_str_t *contact,
                         const pj_str_t *mime_type, const pj_str_t *body, pjsip_rx_data *rdata, pjsua_acc_id acc_id) {
    NSString *f = sp_nsstr(from), *b = sp_nsstr(body), *m = sp_nsstr(mime_type);
    NSString *name = nil, *number = nil;
    sp_parse_uri(f, &name, &number);
    // Ignore "is composing" notifications (MicroSIP does the same).
    if ([m hasPrefix:@"application/im-iscomposing"]) return;
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:messageFrom:name:body:contentType:)])
            [d sipEngine:gEngine messageFrom:number ?: f name:name ?: @"" body:b contentType:m];
    });
}

static void sp_on_pager_status2(pjsua_call_id call_id, const pj_str_t *to, const pj_str_t *body, void *user_data,
                                pjsip_status_code status, const pj_str_t *reason, pjsip_tx_data *tdata,
                                pjsip_rx_data *rdata, pjsua_acc_id acc_id) {
    NSString *t = sp_nsstr(to), *r = sp_nsstr(reason);
    NSString *token = user_data ? (__bridge_transfer NSString *)user_data : @"";
    NSString *number = nil;
    sp_parse_uri(t, NULL, &number);
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:messageStatusTo:token:code:reason:)])
            [d sipEngine:gEngine messageStatusTo:number ?: t token:token code:status reason:r];
    });
}

static void sp_on_mwi_info(pjsua_acc_id acc_id, pjsua_mwi_info *mwi_info) {
    // MicroSIP parses "Voice-Message: new/old" from the NOTIFY body.
    if (!mwi_info || !mwi_info->rdata || !mwi_info->rdata->msg_info.msg || !mwi_info->rdata->msg_info.msg->body) return;
    pjsip_msg_body *mb = mwi_info->rdata->msg_info.msg->body;
    NSString *body = [[NSString alloc] initWithBytes:mb->data length:mb->len encoding:NSUTF8StringEncoding] ?: @"";
    NSInteger newMsgs = 0, oldMsgs = 0;
    for (NSString *line in [body componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        if ([line.lowercaseString hasPrefix:@"voice-message:"]) {
            NSString *v = [[line substringFromIndex:14] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSArray *parts = [v componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/ ("]];
            if (parts.count >= 2) { newMsgs = [parts[0] integerValue]; oldMsgs = [parts[1] integerValue]; }
        }
    }
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:mwiNew:old:)]) [d sipEngine:gEngine mwiNew:newMsgs old:oldMsgs];
    });
}

static void sp_on_dtmf_digit2(pjsua_call_id call_id, const pjsua_dtmf_info *info) {
    NSString *digit = [NSString stringWithFormat:@"%c", (char)info->digit];
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:dtmfDigit:callId:)]) [d sipEngine:gEngine dtmfDigit:digit callId:call_id];
    });
}

static void sp_on_buddy_state(pjsua_buddy_id buddy_id) {
    pjsua_buddy_info bi;
    if (pjsua_buddy_get_info(buddy_id, &bi) != PJ_SUCCESS) return;
    NSString *uri = sp_nsstr(&bi.uri), *text = sp_nsstr(&bi.status_text);
    BOOL online = bi.status == PJSUA_BUDDY_STATUS_ONLINE;
    NSString *number = nil;
    sp_parse_uri(uri, NULL, &number);
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:buddy:online:status:)]) [d sipEngine:gEngine buddy:number ?: uri online:online status:text];
    });
}

static void sp_on_call_transfer_status(pjsua_call_id call_id, int st_code, const pj_str_t *st_text, pj_bool_t final, pj_bool_t *p_cont) {
    NSString *t = sp_nsstr(st_text);
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:transferStatus:code:reason:final:)])
            [d sipEngine:gEngine transferStatus:call_id code:st_code reason:t final:final];
    });
    // MicroSIP hangs up the transferred leg once the transfer succeeded.
    if (final && st_code / 100 == 2) {
        *p_cont = PJ_FALSE;
        pjsua_call_hangup(call_id, 0, NULL, NULL);
    }
}

static void sp_log_writer(int level, const char *data, int len) {
    NSString *line = [[NSString alloc] initWithBytes:data length:(NSUInteger)len encoding:NSUTF8StringEncoding];
    if (!line) return;
#if DEBUG
    NSLog(@"%@", [line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]);
#endif
    id<SPSipEngineDelegate> d = gEngine.delegate;
    if ([d respondsToSelector:@selector(sipEngine:log:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [gEngine.delegate sipEngine:gEngine log:line]; });
    }
}

@implementation SPSipEngine

+ (instancetype)shared {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ gEngine = [[SPSipEngine alloc] initPrivate]; });
    return gEngine;
}

- (instancetype)initPrivate {
    if ((self = [super init])) {
        _accIds = [NSMutableDictionary dictionary];
        _accConfigs = [NSMutableDictionary dictionary];
        _localAccountId = PJSUA_INVALID_ID;
        _currentCapDev = NSNotFound;
        _queue = dispatch_queue_create("sipphone.engine", DISPATCH_QUEUE_SERIAL);
        _transportUDP = _transportTCP = _transportTLS = PJSUA_INVALID_ID;
        _retained = [NSMutableArray array];
        _recorders = [NSMutableDictionary dictionary];
        _buddies = [NSMutableDictionary dictionary];
        _incomingHeaders = [NSMutableDictionary dictionary];
        _microphoneLevel = 1.0f;
        _speakerLevel = 1.0f;
    }
    return self;
}

/// Keeps an NSString alive for as long as the engine needs the C pointer.
- (pj_str_t)keep:(NSString *)s {
    NSString *copy = [s ?: @"" copy];
    @synchronized (self) {
        if (self.retained.count > 512) [self.retained removeObjectsInRange:NSMakeRange(0, 256)];
        [self.retained addObject:copy];
    }
    return pj_str((char *)copy.UTF8String);
}

- (BOOL)isRunning {
    return pjsua_get_state() == PJSUA_STATE_RUNNING;
}

#pragma mark Lifecycle

- (BOOL)startWithConfig:(SPEngineConfig *)config error:(NSError **)error {
    if (self.isRunning) [self stop];
    self.config = config;
    [self.retained removeAllObjects];

    pj_status_t status = pjsua_create();
    if (status != PJ_SUCCESS) { if (error) *error = sp_error(status, @"pjsua_create"); return NO; }
    sp_register_thread();

    pjsip_cfg()->endpt.disable_rport = config.rport ? PJ_FALSE : PJ_TRUE;

    pjsua_config ua_cfg;
    pjsua_logging_config log_cfg;
    pjsua_media_config media_cfg;
    pjsua_config_default(&ua_cfg);
    pjsua_logging_config_default(&log_cfg);
    pjsua_media_config_default(&media_cfg);

    ua_cfg.user_agent = [self keep:config.userAgent];
    ua_cfg.cb.on_reg_state2 = &sp_on_reg_state2;
    ua_cfg.cb.on_reg_started2 = &sp_on_reg_started2;
    ua_cfg.cb.on_incoming_call = &sp_on_incoming_call;
    ua_cfg.cb.on_call_state = &sp_on_call_state;
    ua_cfg.cb.on_call_media_state = &sp_on_call_media_state;
    ua_cfg.cb.on_call_media_event = &sp_on_call_media_event;
    ua_cfg.cb.on_pager2 = &sp_on_pager2;
    ua_cfg.cb.on_pager_status2 = &sp_on_pager_status2;
    ua_cfg.cb.on_mwi_info = &sp_on_mwi_info;
    ua_cfg.cb.on_dtmf_digit2 = &sp_on_dtmf_digit2;
    ua_cfg.cb.on_buddy_state = &sp_on_buddy_state;
    ua_cfg.cb.on_call_transfer_status = &sp_on_call_transfer_status;
    ua_cfg.srtp_secure_signaling = 0;
    ua_cfg.max_calls = 8;

    unsigned i = 0;
    for (NSString *s in config.stunServers) {
        if (i >= PJ_ARRAY_SIZE(ua_cfg.stun_srv)) break;
        NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) ua_cfg.stun_srv[i++] = [self keep:t];
    }
    ua_cfg.stun_srv_cnt = i;
    i = 0;
    for (NSString *s in config.nameservers) {
        if (i >= PJ_ARRAY_SIZE(ua_cfg.nameserver)) break;
        NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) ua_cfg.nameserver[i++] = [self keep:t];
    }
    ua_cfg.nameserver_count = i;

    log_cfg.level = (unsigned)config.logLevel;
    log_cfg.console_level = (unsigned)config.logLevel;
    log_cfg.cb = &sp_log_writer;
    if (config.logFilePath.length) log_cfg.log_filename = [self keep:config.logFilePath];

    media_cfg.no_vad = config.vad ? PJ_FALSE : PJ_TRUE;
    media_cfg.ec_tail_len = config.echoCanceller ? 20 : 0;
    media_cfg.enable_ice = PJ_FALSE;
    // MicroSIP derives clock rate from the highest enabled codec; 16 kHz is a safe
    // default on Apple hardware and keeps wideband codecs unresampled.
    media_cfg.clock_rate = 16000;
    media_cfg.snd_clock_rate = 0;
    media_cfg.snd_auto_close_time = 1;

    status = pjsua_init(&ua_cfg, &log_cfg, &media_cfg);
    if (status != PJ_SUCCESS) { pjsua_destroy(); if (error) *error = sp_error(status, @"pjsua_init"); return NO; }

    // Transports (MicroSIP creates UDP, TCP and TLS up front).
    pjsua_transport_config tcfg;
    pjsua_transport_config_default(&tcfg);
    // MicroSIP binds 5060 for its local account when no source port is set; fall back to any port.
    tcfg.port = config.sourcePort > 0 ? (unsigned)config.sourcePort : 5060;
    pjsua_transport_id tid = PJSUA_INVALID_ID;
    if (pjsua_transport_create(PJSIP_TRANSPORT_UDP, &tcfg, &tid) != PJ_SUCCESS && tcfg.port) {
        tcfg.port = 0;
        pjsua_transport_create(PJSIP_TRANSPORT_UDP, &tcfg, &tid);
    }
    self.transportUDP = tid;
    tcfg.port = 0;
    tid = PJSUA_INVALID_ID;
    pjsua_transport_create(PJSIP_TRANSPORT_TCP, &tcfg, &tid);
    self.transportTCP = tid;
    tid = PJSUA_INVALID_ID;
    pjsua_transport_create(PJSIP_TRANSPORT_TLS, &tcfg, &tid);
    self.transportTLS = tid;

    status = pjsua_start();
    if (status != PJ_SUCCESS) { pjsua_destroy(); if (error) *error = sp_error(status, @"pjsua_start"); return NO; }

    // MicroSIP: PJAccountAddLocal — a registrar-less account so direct IP calls
    // (sip:user@192.168.1.10) work in and out, and incoming calls not matching
    // the SIP account still have an owner.
    if (self.transportUDP != PJSUA_INVALID_ID) {
        pjsua_acc_id lid = PJSUA_INVALID_ID;
        if (pjsua_acc_add_local(self.transportUDP, PJ_FALSE, &lid) == PJ_SUCCESS) {
            self.localAccountId = lid;
            pjsua_acc_config lc;
            pj_pool_t *pool = pjsua_pool_create("lacc", 512, 512);
            if (pjsua_acc_get_config(lid, pool, &lc) == PJ_SUCCESS) {
                lc.vid_in_auto_show = PJ_FALSE;
                lc.vid_out_auto_transmit = config.videoEnabled ? PJ_TRUE : PJ_FALSE;
                lc.vid_cap_dev = [self preferredCaptureDevice];
                pjsua_acc_modify(lid, &lc);
            }
            pj_pool_release(pool);
        }
    }

    if (config.manualAudioActivation) {
        pjsua_set_no_snd_dev();
    }
    [self x_applyAudioCodecOrder:config.audioCodecs];
    [self configureVideoCodecs];
    return YES;
}

- (void)stop {
    if (pjsua_get_state() == PJSUA_STATE_NULL) return;
    sp_register_thread();
    [self.recorders enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, NSNumber *v, BOOL *stop) { pjsua_recorder_destroy(v.intValue); }];
    [self.recorders removeAllObjects];
    [self.buddies removeAllObjects];
    pjsua_destroy();
    self.localAccountId = PJSUA_INVALID_ID;
    @synchronized (self) { [self.accIds removeAllObjects]; }
    _currentCapDev = NSNotFound;
}

#pragma mark Account

/// MicroSIP: CmainDlg::PJAccountConfig
- (void)buildAccountConfig:(pjsua_acc_config *)cfg from:(SPAccountConfig *)a {
    pjsua_acc_config_default(cfg);
    NSString *host = a.domain.length ? a.domain : a.server;
    NSString *transportSuffix = @"";
    if ([a.transport isEqualToString:@"tcp"]) transportSuffix = @";transport=tcp";
    else if ([a.transport isEqualToString:@"tls"]) transportSuffix = @";transport=tls";

    NSString *idURI = [NSString stringWithFormat:@"sip:%@@%@", a.username, host];
    if (a.displayName.length) idURI = [NSString stringWithFormat:@"\"%@\" <%@>", a.displayName, idURI];
    cfg->id = [self keep:idURI];

    if (a.server.length) {
        NSString *reg = [NSString stringWithFormat:@"sip:%@", a.server];
        if (a.port > 0 && [a.server rangeOfString:@":"].location == NSNotFound) reg = [reg stringByAppendingFormat:@":%ld", (long)a.port];
        cfg->reg_uri = [self keep:[reg stringByAppendingString:transportSuffix]];
        cfg->register_on_acc_add = PJ_TRUE;
    } else {
        cfg->register_on_acc_add = PJ_FALSE;
    }
    cfg->reg_timeout = (unsigned)MAX(a.registerRefresh, 60);
    cfg->ka_interval = (unsigned)a.keepAlive;

    // Proxies
    // With no explicit proxy, route every request (INVITE, MESSAGE, SUBSCRIBE…) through the
    // registrar itself, so a non-standard port (e.g. FreePBX chan_pjsip on 5160) is used
    // for calls too, not only for REGISTER.
    NSString *proxyList = a.proxy.length ? a.proxy : a.server;
    unsigned pcount = 0;
    for (NSString *p in [proxyList componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",; "]]) {
        NSString *t = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!t.length || pcount >= PJ_ARRAY_SIZE(cfg->proxy)) continue;
        NSString *uri = [t hasPrefix:@"sip:"] ? t : [@"sip:" stringByAppendingString:t];
        // MicroSIP appends the account port to proxies that have none.
        NSString *hostPart = [uri substringFromIndex:4];
        if (a.port > 0 && [hostPart rangeOfString:@":"].location == NSNotFound) uri = [uri stringByAppendingFormat:@":%ld", (long)a.port];
        uri = [uri stringByAppendingFormat:@"%@;lr", transportSuffix];
        cfg->proxy[pcount++] = [self keep:uri];
    }
    cfg->proxy_cnt = pcount;

    // Credentials
    cfg->cred_count = 1;
    cfg->cred_info[0].realm = pj_str("*");
    cfg->cred_info[0].scheme = pj_str("Digest");
    cfg->cred_info[0].username = [self keep:a.authID.length ? a.authID : a.username];
    cfg->cred_info[0].data_type = PJSIP_CRED_DATA_PLAIN_PASSWD;
    cfg->cred_info[0].data = [self keep:a.password];

    // SRTP
    if ([a.srtp isEqualToString:@"optional"]) cfg->use_srtp = PJMEDIA_SRTP_OPTIONAL;
    else if ([a.srtp isEqualToString:@"mandatory"]) cfg->use_srtp = PJMEDIA_SRTP_MANDATORY;
    else cfg->use_srtp = PJMEDIA_SRTP_DISABLED;
    cfg->srtp_secure_signaling = 0;

    if ([a.transport isEqualToString:@"tcp"] && self.transportTCP != PJSUA_INVALID_ID) cfg->transport_id = self.transportTCP;
    else if ([a.transport isEqualToString:@"tls"] && self.transportTLS != PJSUA_INVALID_ID) cfg->transport_id = self.transportTLS;
    else if (self.transportUDP != PJSUA_INVALID_ID) cfg->transport_id = self.transportUDP;

    if (a.disableSessionTimer) cfg->use_timer = PJSUA_SIP_TIMER_INACTIVE;
    if (a.publicAddr.length) cfg->rtp_cfg.public_addr = [self keep:a.publicAddr];
    cfg->rtp_cfg.qos_type = PJ_QOS_TYPE_VOICE;
    if (self.config.rtpPortMin > 0) {
        cfg->rtp_cfg.port = (unsigned)self.config.rtpPortMin;
        if (self.config.rtpPortMax > self.config.rtpPortMin)
            cfg->rtp_cfg.port_range = (unsigned)(self.config.rtpPortMax - self.config.rtpPortMin);
    }
    cfg->ice_cfg_use = PJSUA_ICE_CONFIG_USE_CUSTOM;
    cfg->ice_cfg.enable_ice = a.ice ? PJ_TRUE : PJ_FALSE;
    cfg->allow_via_rewrite = a.allowRewrite ? PJ_TRUE : PJ_FALSE;
    cfg->allow_sdp_nat_rewrite = cfg->allow_via_rewrite;
    cfg->allow_contact_rewrite = a.allowRewrite ? 2 : PJ_FALSE;
    cfg->contact_rewrite_method = PJSUA_CONTACT_REWRITE_ALWAYS_UPDATE | PJSUA_CONTACT_REWRITE_UNREGISTER;
    cfg->publish_enabled = a.publish ? PJ_TRUE : PJ_FALSE;
    cfg->mwi_enabled = a.mwi ? PJ_TRUE : PJ_FALSE;

    // Video: windows are embedded by the app (not shown by PJSIP); the camera is sent
    // whenever a video stream is negotiated. Audio-only calls simply have vid_cnt = 0.
    cfg->vid_in_auto_show = PJ_FALSE;
    cfg->vid_out_auto_transmit = self.config.videoEnabled ? PJ_TRUE : PJ_FALSE;
    cfg->vid_cap_dev = [self preferredCaptureDevice];
    cfg->vid_rend_dev = PJMEDIA_VID_DEFAULT_RENDER_DEV;

    // Push notification support (RFC 8599) for iOS.
    if (a.registerContactURIParams.length) cfg->reg_contact_uri_params = [self keep:a.registerContactURIParams];
}

- (pjsua_acc_id)accForKey:(NSString *)key {
    NSNumber *n;
    @synchronized (self) {
        n = key.length ? self.accIds[key] : nil;
        if (!n && self.defaultAccountKey.length) n = self.accIds[self.defaultAccountKey];
    }
    if (n && pjsua_acc_is_valid(n.intValue)) return n.intValue;
    if (pjsua_acc_is_valid(self.localAccountId)) return self.localAccountId;
    return pjsua_acc_get_default();
}

- (nullable SPAccountConfig *)configForKey:(NSString *)key {
    @synchronized (self) {
        SPAccountConfig *c = key.length ? self.accConfigs[key] : nil;
        if (!c && self.defaultAccountKey.length) c = self.accConfigs[self.defaultAccountKey];
        return c;
    }
}

- (BOOL)x_addOrUpdateAccount:(SPAccountConfig *)account key:(NSString *)key error:(NSError **)error {
    if (!self.isRunning) { if (error) *error = sp_error(PJ_EINVALIDOP, @"engine not running"); return NO; }
    sp_register_thread();
    [self x_removeAccountWithKey:key];
    if (!account.username.length) return YES;
    @synchronized (self) { self.accConfigs[key] = account; }
    pjsua_acc_config cfg;
    pj_pool_t *pool = pjsua_pool_create("acc-hdr", 512, 512);
    [self buildAccountConfig:&cfg from:account];
    // Plain loop, not a block: a block would capture a const copy of `cfg`.
    for (NSString *k in account.registerHeaders) {
        pj_str_t hn = [self keep:k], hv = [self keep:account.registerHeaders[k]];
        pj_list_push_back(&cfg.reg_hdr_list, (pjsip_hdr *)pjsip_generic_string_hdr_create(pool, &hn, &hv));
    }
    // Register only after the key is stored, so the first callback can be attributed.
    cfg.register_on_acc_add = PJ_FALSE;
    pjsua_acc_id accId = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_acc_add(&cfg, PJ_FALSE, &accId);
    pj_pool_release(pool);
    if (status != PJ_SUCCESS) {
        @synchronized (self) { [self.accConfigs removeObjectForKey:key]; }
        if (error) *error = sp_error(status, @"pjsua_acc_add");
        return NO;
    }
    @synchronized (self) { self.accIds[key] = @(accId); }
    pjsua_acc_set_online_status(accId, PJ_TRUE);
    if (account.server.length) pjsua_acc_set_registration(accId, PJ_TRUE);
    if ([key isEqualToString:self.defaultAccountKey ?: @""]) pjsua_acc_set_default(accId);
    return YES;
}

- (void)x_removeAccountWithKey:(NSString *)key {
    NSNumber *n;
    @synchronized (self) { n = self.accIds[key]; [self.accIds removeObjectForKey:key]; [self.accConfigs removeObjectForKey:key]; }
    if (n && self.isRunning && pjsua_acc_is_valid(n.intValue)) {
        sp_register_thread();
        pjsua_acc_del(n.intValue);
    }
}

- (void)x_removeAllAccounts {
    NSArray *keys;
    @synchronized (self) { keys = self.accIds.allKeys; }
    for (NSString *k in keys) [self x_removeAccountWithKey:k];
}

- (void)setDefaultAccountKey:(NSString *)key {
    _defaultAccountKey = [key copy];
    NSString *k = [key copy];
    [self async:^{
        NSNumber *n;
        @synchronized (self) { n = k.length ? self.accIds[k] : nil; }
        if (n && self.isRunning && pjsua_acc_is_valid(n.intValue)) pjsua_acc_set_default(n.intValue);
    }];
}

- (void)forEachAccount:(void (^)(pjsua_acc_id acc))block {
    NSArray<NSNumber *> *ids;
    @synchronized (self) { ids = self.accIds.allValues; }
    for (NSNumber *n in ids) if (pjsua_acc_is_valid(n.intValue)) block(n.intValue);
}

- (void)x_refreshRegistration {
    if (!self.isRunning) return;
    sp_register_thread();
    [self forEachAccount:^(pjsua_acc_id acc) {
        pjsua_acc_config c; pj_pool_t *pool = pjsua_pool_create("r", 256, 256);
        if (pjsua_acc_get_config(acc, pool, &c) == PJ_SUCCESS && c.reg_uri.slen > 0) pjsua_acc_set_registration(acc, PJ_TRUE);
        pj_pool_release(pool);
    }];
}

- (void)x_unregister {
    if (!self.isRunning) return;
    sp_register_thread();
    [self forEachAccount:^(pjsua_acc_id acc) { pjsua_acc_set_registration(acc, PJ_FALSE); }];
}

/// MicroSIP: GetSIPURI (global.cpp) — turns a dialed number into a SIP URI.
- (NSString *)sipURIForNumber:(NSString *)number accountKey:(NSString *)key {
    SPAccountConfig *account = [self configForKey:key];
    NSString *n = [number stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([n hasPrefix:@"sip:"] || [n hasPrefix:@"sips:"] || [n hasPrefix:@"tel:"]) return n;
    NSString *domain = account.domain.length ? account.domain : account.server;
    NSString *uri;
    if ([n rangeOfString:@"@"].location != NSNotFound || !domain.length) {
        uri = [@"sip:" stringByAppendingString:n];
    } else {
        NSString *user = [n stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLUserAllowedCharacterSet] ?: n;
        uri = [NSString stringWithFormat:@"sip:%@@%@", user, domain];
    }
    if ([account.transport isEqualToString:@"tcp"]) uri = [uri stringByAppendingString:@";transport=tcp"];
    else if ([account.transport isEqualToString:@"tls"]) uri = [uri stringByAppendingString:@";transport=tls"];
    return uri;
}

#pragma mark Calls

- (void)audioOnlySetting:(pjsua_call_setting *)opt {
    pjsua_call_setting_default(opt);
    opt->aud_cnt = 1;
    opt->vid_cnt = 0;
}

- (void)setting:(pjsua_call_setting *)opt video:(BOOL)video {
    [self audioOnlySetting:opt];
    opt->vid_cnt = (video && self.config.videoEnabled && pjsua_vid_dev_count() > 0) ? 1 : 0;
}

/// Keeps the call's current video stream when re-INVITEing (e.g. unhold).
- (void)setting:(pjsua_call_setting *)opt keepingVideoOf:(pjsua_call_id)callId {
    pjsua_call_info ci;
    BOOL video = NO;
    if (pjsua_call_get_info(callId, &ci) == PJ_SUCCESS) {
        for (unsigned i = 0; i < ci.media_cnt; i++)
            if (ci.media[i].type == PJMEDIA_TYPE_VIDEO && ci.media[i].status != PJSUA_CALL_MEDIA_NONE) video = YES;
    }
    [self setting:opt video:video];
}

- (NSInteger)x_makeCall:(NSString *)destination headers:(NSDictionary<NSString *,NSString *> *)headers accountKey:(NSString *)key video:(BOOL)video error:(NSError **)error {
    if (!self.isRunning) { if (error) *error = sp_error(PJ_EINVALIDOP, @"engine not running"); return -1; }
    sp_register_thread();
    NSString *uri = [self sipURIForNumber:destination accountKey:key];
    pj_str_t dst = [self keep:uri];
    pjsua_call_setting opt;
    [self setting:&opt video:video];

    pjsua_msg_data md;
    pjsua_msg_data_init(&md);
    pj_pool_t *pool = pjsua_pool_create("call-hdr", 512, 512);
    for (NSString *k in headers) {
        pj_str_t hn = [self keep:k], hv = [self keep:headers[k]];
        pj_list_push_back(&md.hdr_list, (pjsip_hdr *)pjsip_generic_string_hdr_create(pool, &hn, &hv));
    }
    pjsua_acc_id acc = [self accForKey:key];
    pjsua_call_id cid = PJSUA_INVALID_ID;
    pj_status_t status = pjsua_call_make_call(acc, &dst, &opt, NULL, &md, &cid);
    pj_pool_release(pool);
    if (status != PJ_SUCCESS) { if (error) *error = sp_error(status, @"Call failed"); return -1; }
    return cid;
}

- (BOOL)x_answerCall:(NSInteger)callId code:(NSInteger)code video:(BOOL)video {
    if (!self.isRunning || !pjsua_call_is_active((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    pjsua_call_setting opt;
    [self setting:&opt video:video];
    return pjsua_call_answer2((pjsua_call_id)callId, &opt, (unsigned)(code ?: 200), NULL, NULL) == PJ_SUCCESS;
}

- (BOOL)x_hangupCall:(NSInteger)callId code:(NSInteger)code {
    if (!self.isRunning || !pjsua_call_is_active((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    return pjsua_call_hangup((pjsua_call_id)callId, (unsigned)code, NULL, NULL) == PJ_SUCCESS;
}

- (NSString *)keyForCall:(NSInteger)callId {
    pjsua_call_info ci;
    if (pjsua_call_get_info((pjsua_call_id)callId, &ci) != PJ_SUCCESS) return @"";
    return sp_key_for_acc(ci.acc_id);
}

- (BOOL)x_redirectCall:(NSInteger)callId to:(NSString *)destination {
    if (!self.isRunning || !pjsua_call_is_active((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    pjsua_msg_data md;
    pjsua_msg_data_init(&md);
    pj_pool_t *pool = pjsua_pool_create("redirect", 256, 256);
    pj_str_t hn = pj_str("Contact");
    pj_str_t hv = [self keep:[NSString stringWithFormat:@"<%@>", [self sipURIForNumber:destination accountKey:[self keyForCall:callId]]]];
    pj_list_push_back(&md.hdr_list, (pjsip_hdr *)pjsip_generic_string_hdr_create(pool, &hn, &hv));
    pj_status_t st = pjsua_call_answer((pjsua_call_id)callId, 302, NULL, &md);
    pj_pool_release(pool);
    return st == PJ_SUCCESS;
}

- (void)x_hangupAll {
    if (!self.isRunning) return;
    sp_register_thread();
    pjsua_call_hangup_all();
}

- (BOOL)x_setHold:(BOOL)hold callId:(NSInteger)callId {
    if (!self.isRunning || !pjsua_call_is_active((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    if (hold) return pjsua_call_set_hold((pjsua_call_id)callId, NULL) == PJ_SUCCESS;
    pjsua_call_setting opt;
    [self setting:&opt keepingVideoOf:(pjsua_call_id)callId];
    opt.flag = PJSUA_CALL_UNHOLD;
    return pjsua_call_reinvite2((pjsua_call_id)callId, &opt, NULL) == PJ_SUCCESS;
}

- (BOOL)x_sendDTMF:(NSString *)digits callId:(NSInteger)callId method:(SPDTMFMethod)method {
    if (!self.isRunning || !pjsua_call_has_media((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    pjsua_call_send_dtmf_param p;
    pjsua_call_send_dtmf_param_default(&p);
    p.digits = [self keep:digits];
    p.method = (method == SPDTMFMethodSIPInfo) ? PJSUA_DTMF_METHOD_SIP_INFO : PJSUA_DTMF_METHOD_RFC2833;
    return pjsua_call_send_dtmf((pjsua_call_id)callId, &p) == PJ_SUCCESS;
}

- (BOOL)x_transferCall:(NSInteger)callId to:(NSString *)destination {
    if (!self.isRunning || !pjsua_call_is_active((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    pj_str_t dst = [self keep:[self sipURIForNumber:destination accountKey:[self keyForCall:callId]]];
    return pjsua_call_xfer((pjsua_call_id)callId, &dst, NULL) == PJ_SUCCESS;
}

- (BOOL)x_attendedTransferCall:(NSInteger)callId toCall:(NSInteger)otherCallId {
    if (!self.isRunning) return NO;
    sp_register_thread();
    return pjsua_call_xfer_replaces((pjsua_call_id)callId, (pjsua_call_id)otherCallId, PJSUA_XFER_NO_REQUIRE_REPLACES, NULL) == PJ_SUCCESS;
}

/// MicroSIP: conference button — joins the audio of every active call.
- (void)x_conferenceAll {
    if (!self.isRunning) return;
    sp_register_thread();
    pjsua_call_id ids[PJSUA_MAX_CALLS];
    unsigned count = PJSUA_MAX_CALLS;
    pjsua_enum_calls(ids, &count);
    NSMutableArray<NSNumber *> *slots = [NSMutableArray array];
    for (unsigned i = 0; i < count; i++) {
        pjsua_call_info ci;
        if (pjsua_call_get_info(ids[i], &ci) != PJ_SUCCESS) continue;
        if (ci.media_status == PJSUA_CALL_MEDIA_LOCAL_HOLD) {
            pjsua_call_setting opt; [self setting:&opt keepingVideoOf:ids[i]]; opt.flag = PJSUA_CALL_UNHOLD;
            pjsua_call_reinvite2(ids[i], &opt, NULL);
        }
        if (ci.conf_slot != PJSUA_INVALID_ID) [slots addObject:@(ci.conf_slot)];
    }
    for (NSNumber *a in slots) for (NSNumber *b in slots) {
        if (![a isEqual:b]) pjsua_conf_connect(a.intValue, b.intValue);
    }
}

- (SPCallInfo *)callInfo:(NSInteger)callId {
    if (!self.isRunning) return nil;
    sp_register_thread();
    return sp_call_info((pjsua_call_id)callId);
}

- (NSArray<SPCallInfo *> *)activeCalls {
    if (!self.isRunning) return @[];
    sp_register_thread();
    pjsua_call_id ids[PJSUA_MAX_CALLS];
    unsigned count = PJSUA_MAX_CALLS;
    pjsua_enum_calls(ids, &count);
    NSMutableArray *r = [NSMutableArray array];
    for (unsigned i = 0; i < count; i++) {
        SPCallInfo *info = sp_call_info(ids[i]);
        if (info) [r addObject:info];
    }
    return r;
}

#pragma mark Video

- (pjmedia_vid_dev_index)preferredCaptureDevice {
    unsigned count = pjsua_vid_dev_count();
    for (unsigned i = 0; i < count; i++) {
        pjmedia_vid_dev_info vdi;
        if (pjsua_vid_dev_get_info(i, &vdi) != PJ_SUCCESS || vdi.dir != PJMEDIA_DIR_CAPTURE) continue;
        NSString *name = [[NSString stringWithUTF8String:vdi.name] lowercaseString];
        if ([name containsString:@"front"] || [name containsString:@"facetime"]) return (pjmedia_vid_dev_index)i;
    }
    return PJMEDIA_VID_DEFAULT_CAPTURE_DEV;
}

- (NSArray<NSNumber *> *)captureDevices {
    NSMutableArray *r = [NSMutableArray array];
    unsigned count = pjsua_vid_dev_count();
    for (unsigned i = 0; i < count; i++) {
        pjmedia_vid_dev_info vdi;
        if (pjsua_vid_dev_get_info(i, &vdi) == PJ_SUCCESS && vdi.dir == PJMEDIA_DIR_CAPTURE
            && strcmp(vdi.driver, "Colorbar") != 0 && strcmp(vdi.driver, "AVI") != 0) [r addObject:@(i)];
    }
    return r;
}

- (NSInteger)videoDeviceCount {
    if (!self.isRunning) return 0;
    sp_register_thread();
    return (NSInteger)[self captureDevices].count;
}

/// H.264 first (Grandstream GXV / Yealink video phones use it), sensible bitrate and size.
- (void)configureVideoCodecs {
    if (!self.isRunning) return;
    pjsua_codec_info ci[32];
    unsigned count = 32;
    if (pjsua_vid_enum_codecs(ci, &count) != PJ_SUCCESS) return;
    for (unsigned i = 0; i < count; i++) {
        NSString *cid = sp_nsstr(&ci[i].codec_id);
        BOOL h264 = [cid.uppercaseString hasPrefix:@"H264"];
        pjsua_vid_codec_set_priority(&ci[i].codec_id, self.config.videoEnabled ? (h264 ? 255 : 128) : 0);
        if (!h264 || !self.config.videoEnabled) continue;
        pjmedia_vid_codec_param p;
        if (pjsua_vid_codec_get_param(&ci[i].codec_id, &p) != PJ_SUCCESS) continue;
        BOOL hd = self.config.videoHeight >= 720;
        p.enc_fmt.det.vid.size.w = hd ? 1280 : 640;
        p.enc_fmt.det.vid.size.h = hd ? 720 : 480;
        p.enc_fmt.det.vid.fps.num = 30;
        p.enc_fmt.det.vid.fps.denum = 1;
        p.dec_fmt.det.vid.size = p.enc_fmt.det.vid.size;
        NSInteger kbps = self.config.videoBitrateKbps > 0 ? self.config.videoBitrateKbps : (hd ? 1536 : 768);
        p.enc_fmt.det.vid.avg_bps = (pj_uint32_t)(kbps * 1000);
        p.enc_fmt.det.vid.max_bps = (pj_uint32_t)(kbps * 1600);
        // Advertise H.264 level 3.1 (42e01f, up to 1280x720@30) instead of PJSIP's
        // level 3.0 (42e01e): the remote phone sizes the video it sends us from this.
        for (unsigned j = 0; j < p.dec_fmtp.cnt; j++) {
            if (pj_stricmp2(&p.dec_fmtp.param[j].name, "profile-level-id") == 0)
                p.dec_fmtp.param[j].val = pj_str((char *)(hd ? "42e01f" : "42e01e"));
        }
        pjsua_vid_codec_set_param(&ci[i].codec_id, &p);
    }
}

- (pjsua_vid_win_id)incomingWindowForCall:(pjsua_call_id)callId {
    pjsua_call_info ci;
    if (pjsua_call_get_info(callId, &ci) != PJ_SUCCESS) return PJSUA_INVALID_ID;
    for (unsigned i = 0; i < ci.media_cnt; i++) {
        if (ci.media[i].type == PJMEDIA_TYPE_VIDEO && ci.media[i].stream.vid.win_in != PJSUA_INVALID_ID)
            return ci.media[i].stream.vid.win_in;
    }
    return PJSUA_INVALID_ID;
}

- (void)x_startPreview {
    if (!self.isRunning || !self.config.videoEnabled) return;
    pjmedia_vid_dev_index dev = [self currentCaptureDevice];
    pjsua_vid_win_id wid = pjsua_vid_preview_get_win(dev);
    if (wid == PJSUA_INVALID_ID) {
        pjsua_vid_preview_param pp;
        pjsua_vid_preview_param_default(&pp);
        pp.show = PJ_FALSE;
        if (pjsua_vid_preview_start(dev, &pp) != PJ_SUCCESS) return;
        wid = pjsua_vid_preview_get_win(dev);
    }
    CGSize sz = CGSizeZero;
    id view = sp_window_view(wid, &sz);
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:previewView:size:)]) [d sipEngine:gEngine previewView:view size:sz];
    });
}

- (void)x_stopPreview {
    if (!self.isRunning) return;
    sp_register_thread();
    for (NSNumber *d in [self captureDevices]) {
        if (pjsua_vid_preview_get_win(d.intValue) != PJSUA_INVALID_ID) pjsua_vid_preview_stop(d.intValue);
    }
    sp_notify(^(id<SPSipEngineDelegate> d) {
        if ([d respondsToSelector:@selector(sipEngine:previewView:size:)]) [d sipEngine:gEngine previewView:nil size:CGSizeZero];
    });
}

- (pjmedia_vid_dev_index)currentCaptureDevice {
    if (_currentCapDev == NSNotFound || _currentCapDev < 0) _currentCapDev = [self preferredCaptureDevice];
    return (pjmedia_vid_dev_index)_currentCapDev;
}

- (BOOL)x_setVideoTransmit:(BOOL)on callId:(NSInteger)callId {
    if (!self.isRunning || !pjsua_call_is_active((pjsua_call_id)callId)) return NO;
    sp_register_thread();
    pjsua_call_vid_strm_op_param p;
    pjsua_call_vid_strm_op_param_default(&p);
    p.cap_dev = [self currentCaptureDevice];
    pjsua_call_info ci;
    BOOL hasVideo = NO;
    if (pjsua_call_get_info((pjsua_call_id)callId, &ci) == PJ_SUCCESS) {
        for (unsigned i = 0; i < ci.media_cnt; i++)
            if (ci.media[i].type == PJMEDIA_TYPE_VIDEO && ci.media[i].status != PJSUA_CALL_MEDIA_NONE) hasVideo = YES;
    }
    if (on && !hasVideo) {
        p.dir = PJMEDIA_DIR_ENCODING_DECODING;
        return pjsua_call_set_vid_strm((pjsua_call_id)callId, PJSUA_CALL_VID_STRM_ADD, &p) == PJ_SUCCESS;
    }
    return pjsua_call_set_vid_strm((pjsua_call_id)callId, on ? PJSUA_CALL_VID_STRM_START_TRANSMIT : PJSUA_CALL_VID_STRM_STOP_TRANSMIT, &p) == PJ_SUCCESS;
}

- (void)x_switchCameraForCall:(NSInteger)callId {
    if (!self.isRunning) return;
    sp_register_thread();
    NSArray<NSNumber *> *devs = [self captureDevices];
    if (devs.count < 2) return;
    NSUInteger idx = [devs indexOfObject:@([self currentCaptureDevice])];
    NSInteger next = devs[(idx == NSNotFound ? 0 : idx + 1) % devs.count].integerValue;
    BOOL previewing = pjsua_vid_preview_get_win([self currentCaptureDevice]) != PJSUA_INVALID_ID;
    if (previewing) pjsua_vid_preview_stop([self currentCaptureDevice]);
    _currentCapDev = next;
    if (previewing) [self x_startPreview];
    if (callId >= 0 && pjsua_call_is_active((pjsua_call_id)callId)) {
        pjsua_call_vid_strm_op_param p;
        pjsua_call_vid_strm_op_param_default(&p);
        p.cap_dev = (pjmedia_vid_dev_index)next;
        pjsua_call_set_vid_strm((pjsua_call_id)callId, PJSUA_CALL_VID_STRM_CHANGE_CAP_DEV, &p);
    }
}

- (void)x_setCaptureOrientation:(NSInteger)pjOrient {
    if (!self.isRunning) return;
    sp_register_thread();
    pjmedia_orient o = (pjmedia_orient)pjOrient;
    for (int i = (int)pjsua_vid_dev_count() - 1; i >= 0; i--) {
        pjsua_vid_dev_set_setting(i, PJMEDIA_VID_DEV_CAP_ORIENTATION, &o, PJ_TRUE);
    }
}

#pragma mark Audio

- (void)x_applyLevels {
    if (!self.isRunning) return;
    sp_register_thread();
    // Port 0 is the sound device: rx = microphone → bridge, tx = bridge → speaker.
    pjsua_conf_adjust_rx_level(0, self.microphoneMuted ? 0.0f : self.microphoneLevel);
    pjsua_conf_adjust_tx_level(0, self.speakerMuted ? 0.0f : self.speakerLevel);
}

- (void)setMicrophoneMuted:(BOOL)m { _microphoneMuted = m; [self async:^{ [self x_applyLevels]; }]; }
- (void)setSpeakerMuted:(BOOL)m { _speakerMuted = m; [self async:^{ [self x_applyLevels]; }]; }
- (void)setMicrophoneLevel:(float)l { _microphoneLevel = l; [self async:^{ [self x_applyLevels]; }]; }
- (void)setSpeakerLevel:(float)l { _speakerLevel = l; [self async:^{ [self x_applyLevels]; }]; }

/// iOS + CallKit: sound device may only be opened once the audio session is active.
- (void)x_activateAudio {
    if (!self.isRunning) return;
    sp_register_thread();
    pjsua_set_no_snd_dev();
    pjsua_set_snd_dev(PJSUA_SND_DEFAULT_CAPTURE_DEV, PJSUA_SND_DEFAULT_PLAYBACK_DEV);
    pjsua_call_id ids[PJSUA_MAX_CALLS];
    unsigned count = PJSUA_MAX_CALLS;
    pjsua_enum_calls(ids, &count);
    for (unsigned i = 0; i < count; i++) {
        pjsua_call_info ci;
        if (pjsua_call_get_info(ids[i], &ci) != PJ_SUCCESS) continue;
        for (unsigned mi = 0; mi < ci.media_cnt; mi++) {
            if (ci.media[mi].type == PJMEDIA_TYPE_AUDIO &&
                (ci.media[mi].status == PJSUA_CALL_MEDIA_ACTIVE || ci.media[mi].status == PJSUA_CALL_MEDIA_REMOTE_HOLD)) {
                pjsua_conf_port_id slot = ci.media[mi].stream.aud.conf_slot;
                pjsua_conf_connect(0, slot);
                pjsua_conf_connect(slot, 0);
            }
        }
    }
    [self x_applyLevels];
}

- (void)x_deactivateAudio {
    if (!self.isRunning) return;
    sp_register_thread();
    pjsua_set_no_snd_dev();
}

- (BOOL)x_startRecordingCall:(NSInteger)callId toFile:(NSString *)path {
    if (!self.isRunning) return NO;
    @synchronized (self) { if (self.recorders[@(callId)]) return NO; }
    sp_register_thread();
    pj_str_t file = [self keep:path];
    pjsua_recorder_id rid;
    if (pjsua_recorder_create(&file, 0, NULL, -1, 0, &rid) != PJ_SUCCESS) return NO;
    @synchronized (self) { self.recorders[@(callId)] = @(rid); }
    pjsua_call_info ci;
    if (pjsua_call_get_info((pjsua_call_id)callId, &ci) == PJ_SUCCESS && ci.conf_slot != PJSUA_INVALID_ID) {
        pjsua_conf_port_id rp = pjsua_recorder_get_conf_port(rid);
        pjsua_conf_connect(ci.conf_slot, rp);
        pjsua_conf_connect(0, rp);
    }
    return YES;
}

- (void)x_stopRecordingCall:(NSInteger)callId {
    NSNumber *rid;
    @synchronized (self) { rid = self.recorders[@(callId)]; [self.recorders removeObjectForKey:@(callId)]; }
    if (!rid) return;
    sp_register_thread();
    pjsua_recorder_destroy(rid.intValue);
}

#pragma mark Messaging & presence

- (NSString *)x_sendMessage:(NSString *)body to:(NSString *)destination accountKey:(NSString *)key token:(NSString *)token {
    if (!self.isRunning) return nil;
    sp_register_thread();
    pjsua_acc_id acc = [self accForKey:key];
    pj_str_t to = [self keep:[self sipURIForNumber:destination accountKey:key]];
    pj_str_t content = [self keep:body];
    pj_str_t mime = pj_str("text/plain");
    void *ud = (__bridge_retained void *)token;
    if (pjsua_im_send(acc, &to, &mime, &content, NULL, ud) != PJ_SUCCESS) {
        (void)(__bridge_transfer NSString *)ud;
        return nil;
    }
    return token;
}

- (void)x_subscribeBuddy:(NSString *)destination {
    if (!self.isRunning || self.buddies[destination]) return;
    sp_register_thread();
    pjsua_buddy_config bc;
    pjsua_buddy_config_default(&bc);
    bc.uri = [self keep:[self sipURIForNumber:destination accountKey:nil]];
    bc.subscribe = PJ_TRUE;
    pjsua_buddy_id bid;
    if (pjsua_buddy_add(&bc, &bid) == PJ_SUCCESS) self.buddies[destination] = @(bid);
}

- (void)x_unsubscribeBuddy:(NSString *)destination {
    NSNumber *bid = self.buddies[destination];
    if (!bid || !self.isRunning) return;
    sp_register_thread();
    pjsua_buddy_del(bid.intValue);
    [self.buddies removeObjectForKey:destination];
}

- (void)x_publishOnline:(BOOL)online {
    if (!self.isRunning) return;
    sp_register_thread();
    [self forEachAccount:^(pjsua_acc_id acc) { pjsua_acc_set_online_status(acc, online ? PJ_TRUE : PJ_FALSE); }];
}

- (NSInteger)localSIPPort {
    if (!self.isRunning || self.transportUDP == PJSUA_INVALID_ID) return 0;
    sp_register_thread();
    pjsua_transport_info ti;
    if (pjsua_transport_get_info(self.transportUDP, &ti) != PJ_SUCCESS) return 0;
    return pj_sockaddr_get_port(&ti.local_addr);
}

#pragma mark Network

/// MicroSIP: OnTimerNetworkChange → pjsua_handle_ip_change.
- (void)x_handleNetworkChange {
    if (!self.isRunning) return;
    sp_register_thread();
    pjsua_ip_change_param p;
    pjsua_ip_change_param_default(&p);
    pjsua_handle_ip_change(&p);
}

#pragma mark Codecs

- (NSArray<SPCodecInfo *> *)x_availableAudioCodecs {
    if (!self.isRunning) return @[];
    sp_register_thread();
    pjsua_codec_info ci[64];
    unsigned count = 64;
    if (pjsua_enum_codecs(ci, &count) != PJ_SUCCESS) return @[];
    NSMutableArray *r = [NSMutableArray array];
    for (unsigned i = 0; i < count; i++) {
        SPCodecInfo *c = [SPCodecInfo new];
        c.codecId = sp_nsstr(&ci[i].codec_id);
        c.priority = ci[i].priority;
        [r addObject:c];
    }
    return r;
}

/// MicroSIP: PJAudioCodecs — disable all, then enable the configured list in order.
- (void)x_applyAudioCodecOrder:(NSArray<NSString *> *)codecs {
    if (!self.isRunning || codecs.count == 0) return;
    sp_register_thread();
    pjsua_codec_info ci[64];
    unsigned count = 64;
    if (pjsua_enum_codecs(ci, &count) != PJ_SUCCESS) return;
    for (unsigned i = 0; i < count; i++) pjsua_codec_set_priority(&ci[i].codec_id, PJMEDIA_CODEC_PRIO_DISABLED);
    int prio = PJMEDIA_CODEC_PRIO_NORMAL;
    for (NSString *c in codecs) {
        pj_str_t id = pj_str((char *)c.UTF8String);
        pjsua_codec_set_priority(&id, (pj_uint8_t)MAX(prio, 1));
        prio--;
    }
}

#pragma mark - Public API (asynchronous)
//
// PJSIP's Metal video renderer synchronously hops to the main thread while a PJSIP
// worker holds call/dialog locks. If the main thread were blocked in a PJSUA call at
// that moment, both would wait forever. So the main thread never calls PJSUA: every
// operation below runs on a private serial queue, results come back on main.

- (void)async:(dispatch_block_t)block {
    dispatch_async(self.queue, ^{ sp_register_thread(); block(); });
}

- (void)addOrUpdateAccount:(SPAccountConfig *)account key:(NSString *)key completion:(void (^)(NSError *))completion {
    [self async:^{
        NSError *err = nil;
        [self x_addOrUpdateAccount:account key:key error:&err];
        if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(err); });
    }];
}
- (void)removeAccountWithKey:(NSString *)key { [self async:^{ [self x_removeAccountWithKey:key]; }]; }
- (void)removeAllAccounts { [self async:^{ [self x_removeAllAccounts]; }]; }
- (void)refreshRegistration { [self async:^{ [self x_refreshRegistration]; }]; }
- (void)unregister { [self async:^{ [self x_unregister]; }]; }

- (void)makeCall:(NSString *)destination headers:(NSDictionary<NSString *,NSString *> *)headers accountKey:(NSString *)key
           video:(BOOL)video completion:(void (^)(NSInteger, NSError *))completion {
    [self async:^{
        NSError *err = nil;
        NSInteger cid = [self x_makeCall:destination headers:headers accountKey:key video:video error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(cid, err); });
    }];
}
- (BOOL)answerCall:(NSInteger)callId code:(NSInteger)code video:(BOOL)video { [self async:^{ [self x_answerCall:callId code:code video:video]; }]; return YES; }
- (BOOL)hangupCall:(NSInteger)callId code:(NSInteger)code { [self async:^{ [self x_hangupCall:callId code:code]; }]; return YES; }
- (BOOL)redirectCall:(NSInteger)callId to:(NSString *)destination { [self async:^{ [self x_redirectCall:callId to:destination]; }]; return YES; }
- (void)hangupAll { [self async:^{ [self x_hangupAll]; }]; }
- (BOOL)setHold:(BOOL)hold callId:(NSInteger)callId { [self async:^{ [self x_setHold:hold callId:callId]; }]; return YES; }
- (BOOL)sendDTMF:(NSString *)digits callId:(NSInteger)callId method:(SPDTMFMethod)method { [self async:^{ [self x_sendDTMF:digits callId:callId method:method]; }]; return YES; }
- (BOOL)transferCall:(NSInteger)callId to:(NSString *)destination { [self async:^{ [self x_transferCall:callId to:destination]; }]; return YES; }
- (BOOL)attendedTransferCall:(NSInteger)callId toCall:(NSInteger)otherCallId { [self async:^{ [self x_attendedTransferCall:callId toCall:otherCallId]; }]; return YES; }
- (void)conferenceAll { [self async:^{ [self x_conferenceAll]; }]; }

- (void)requestPreview:(BOOL)on { [self async:^{ if (on) [self x_startPreview]; else [self x_stopPreview]; }]; }
- (void)stopPreview { [self requestPreview:NO]; }
- (BOOL)setVideoTransmit:(BOOL)on callId:(NSInteger)callId { [self async:^{ [self x_setVideoTransmit:on callId:callId]; }]; return YES; }
- (void)switchCameraForCall:(NSInteger)callId { [self async:^{ [self x_switchCameraForCall:callId]; }]; }
- (void)setCaptureOrientation:(NSInteger)pjOrient { [self async:^{ [self x_setCaptureOrientation:pjOrient]; }]; }

- (void)callStats:(NSInteger)callId completion:(void (^)(NSString *))completion {
    [self async:^{
        NSMutableArray *parts = [NSMutableArray array];
        pjsua_call_info ci;
        if (self.isRunning && pjsua_call_get_info((pjsua_call_id)callId, &ci) == PJ_SUCCESS) {
            for (unsigned i = 0; i < ci.media_cnt; i++) {
                if (ci.media[i].status == PJSUA_CALL_MEDIA_NONE) continue;
                pjsua_stream_stat st;
                if (pjsua_call_get_stream_stat((pjsua_call_id)callId, i, &st) != PJ_SUCCESS) continue;
                const char *kind = ci.media[i].type == PJMEDIA_TYPE_VIDEO ? "vid" : "aud";
                [parts addObject:[NSString stringWithFormat:
                    @"%s tx(pkt=%u lossByRemote=%u jit=%ums) rx(pkt=%u loss=%u disc=%u jit=%ums) rtt=%ums",
                    kind, st.rtcp.tx.pkt, st.rtcp.tx.loss, st.rtcp.tx.jitter.mean / 1000,
                    st.rtcp.rx.pkt, st.rtcp.rx.loss, st.rtcp.rx.discard, st.rtcp.rx.jitter.mean / 1000,
                    st.rtcp.rtt.mean / 1000]];
            }
        }
        NSString *line = [parts componentsJoinedByString:@" | "];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(line); });
    }];
}

- (void)activateAudio { [self async:^{ [self x_activateAudio]; }]; }
- (void)deactivateAudio { [self async:^{ [self x_deactivateAudio]; }]; }
- (BOOL)startRecordingCall:(NSInteger)callId toFile:(NSString *)path { [self async:^{ [self x_startRecordingCall:callId toFile:path]; }]; return YES; }
- (void)stopRecordingCall:(NSInteger)callId { [self async:^{ [self x_stopRecordingCall:callId]; }]; }

- (NSString *)sendMessage:(NSString *)body to:(NSString *)destination accountKey:(NSString *)key {
    if (!self.isRunning) return nil;
    NSString *token = NSUUID.UUID.UUIDString;
    [self async:^{
        if (![self x_sendMessage:body to:destination accountKey:key token:token]) {
            sp_notify(^(id<SPSipEngineDelegate> d) {
                if ([d respondsToSelector:@selector(sipEngine:messageStatusTo:token:code:reason:)])
                    [d sipEngine:gEngine messageStatusTo:destination token:token code:500 reason:@"send failed"];
            });
        }
    }];
    return token;
}
- (void)subscribeBuddy:(NSString *)destination { [self async:^{ [self x_subscribeBuddy:destination]; }]; }
- (void)unsubscribeBuddy:(NSString *)destination { [self async:^{ [self x_unsubscribeBuddy:destination]; }]; }
- (void)publishOnline:(BOOL)online { [self async:^{ [self x_publishOnline:online]; }]; }
- (void)handleNetworkChange { [self async:^{ [self x_handleNetworkChange]; }]; }
- (void)applyAudioCodecOrder:(NSArray<NSString *> *)codecs { [self async:^{ [self x_applyAudioCodecOrder:codecs]; }]; }
- (void)availableAudioCodecs:(void (^)(NSArray<SPCodecInfo *> *))completion {
    [self async:^{
        NSArray *r = [self x_availableAudioCodecs];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(r); });
    }];
}

/// Stops the engine on its queue; `completion` runs on main afterwards.
- (void)shutdown:(dispatch_block_t)completion {
    [self async:^{
        [self x_hangupAll];
        [self x_unregister];
        [self stop];
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
    }];
}

@end
