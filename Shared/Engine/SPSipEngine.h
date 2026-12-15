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
 * SPSipEngine is the Objective-C façade over the PJSUA C API. It plays the
 * role that CmainDlg's PJCreate / PJAccountAdd / on_* callbacks play in
 * MicroSIP (mainDlg.cpp), but has no UI: all events are delivered to the
 * delegate on the main queue.
 */

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SPRegistrationState) {
    SPRegistrationStateNone = 0,
    SPRegistrationStateRegistering,
    SPRegistrationStateRegistered,
    SPRegistrationStateUnregistered,
    SPRegistrationStateFailed,
};

typedef NS_ENUM(NSInteger, SPCallState) {
    SPCallStateNull = 0,
    SPCallStateCalling,
    SPCallStateIncoming,
    SPCallStateEarly,
    SPCallStateConnecting,
    SPCallStateConfirmed,
    SPCallStateDisconnected,
};

typedef NS_ENUM(NSInteger, SPMediaState) {
    SPMediaStateNone = 0,
    SPMediaStateActive,
    SPMediaStateLocalHold,
    SPMediaStateRemoteHold,
    SPMediaStateError,
};

/// Same numbering as MicroSIP's accountSettings.DTMFMethod.
typedef NS_ENUM(NSInteger, SPDTMFMethod) {
    SPDTMFMethodAuto = 0,
    SPDTMFMethodInband = 1,
    SPDTMFMethodRFC2833 = 2,
    SPDTMFMethodSIPInfo = 3,
};

/// Global (endpoint) configuration. Mirrors the global part of MicroSIP's AccountSettings.
@interface SPEngineConfig : NSObject
@property (nonatomic, copy) NSString *userAgent;
@property (nonatomic, copy) NSArray<NSString *> *stunServers;
@property (nonatomic, copy) NSArray<NSString *> *nameservers;
/// Ordered list of enabled audio codec ids, e.g. @[@"opus/48000/2", @"PCMA/8000/1"]. Empty = PJSIP defaults.
@property (nonatomic, copy) NSArray<NSString *> *audioCodecs;
@property (nonatomic) BOOL vad;
@property (nonatomic) BOOL echoCanceller;
@property (nonatomic) BOOL rport;
@property (nonatomic) NSInteger sourcePort;
@property (nonatomic) NSInteger rtpPortMin;
@property (nonatomic) NSInteger rtpPortMax;
@property (nonatomic) NSInteger logLevel;
@property (nonatomic, copy, nullable) NSString *logFilePath;
/// When YES the engine starts without opening the sound device. Used on iOS where
/// CallKit owns the audio session; call -activateAudio from provider:didActivateAudioSession:.
@property (nonatomic) BOOL manualAudioActivation;
/// Video calls (H.264 via VideoToolbox). MicroSIP: _GLOBAL_VIDEO / disableVideo.
@property (nonatomic) BOOL videoEnabled;
/// Target video bitrate in kbit/s (0 = PJSIP default).
@property (nonatomic) NSInteger videoBitrateKbps;
/// Encoder height: 480 (VGA) or 720 (HD). Default 720.
@property (nonatomic) NSInteger videoHeight;
@end

/// One SIP account. Mirrors MicroSIP's `struct Account` (global.h).
@interface SPAccountConfig : NSObject
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *username;
@property (nonatomic, copy) NSString *domain;
@property (nonatomic, copy) NSString *server;      // registrar; empty = no REGISTER
@property (nonatomic, copy) NSString *proxy;       // outbound proxies, separated by ',' or ';'
@property (nonatomic) NSInteger port;              // 0 = default
@property (nonatomic, copy) NSString *authID;
@property (nonatomic, copy) NSString *password;
@property (nonatomic, copy) NSString *transport;   // udp | tcp | tls
@property (nonatomic, copy) NSString *srtp;        // "" | optional | mandatory
@property (nonatomic, copy) NSString *publicAddr;
@property (nonatomic) NSInteger registerRefresh;   // seconds
@property (nonatomic) NSInteger keepAlive;         // seconds
@property (nonatomic) BOOL publish;
@property (nonatomic) BOOL ice;
@property (nonatomic) BOOL allowRewrite;
@property (nonatomic) BOOL disableSessionTimer;
@property (nonatomic) BOOL mwi;
/// Extra parameters appended to the Contact URI in REGISTER only,
/// e.g. RFC 8599 ";pn-provider=apns;pn-param=TEAM.bundle.voip;pn-prid=TOKEN".
@property (nonatomic, copy) NSString *registerContactURIParams;
/// Extra headers added to REGISTER requests (e.g. X-Push-Token).
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *registerHeaders;
@end

@interface SPCallInfo : NSObject
@property (nonatomic) NSInteger callId;
@property (nonatomic, copy) NSString *sipCallId;
/// Key of the account the call belongs to ("" = local / IP account).
@property (nonatomic, copy) NSString *accountKey;
@property (nonatomic, copy) NSString *remoteURI;
@property (nonatomic, copy) NSString *remoteName;
@property (nonatomic, copy) NSString *remoteNumber;
@property (nonatomic) SPCallState state;
@property (nonatomic, copy) NSString *stateText;
@property (nonatomic) NSInteger lastStatusCode;
@property (nonatomic, copy) NSString *lastStatusText;
@property (nonatomic) SPMediaState mediaState;
@property (nonatomic) BOOL incoming;
@property (nonatomic) NSTimeInterval connectDuration;
@property (nonatomic) BOOL secureMedia;
@property (nonatomic, copy) NSString *codec;
@property (nonatomic, copy) NSDictionary<NSString *, NSString *> *headers;
/// A video stream is negotiated and active.
@property (nonatomic) BOOL hasVideo;
/// We are sending our camera.
@property (nonatomic) BOOL videoTransmitting;
/// The remote side offered video (incoming call or re-INVITE).
@property (nonatomic) BOOL remoteOfferedVideo;
/// Native view showing the remote video (UIView / NSView, or NSWindow on macOS), if any.
@property (nonatomic, strong, nullable) id remoteVideoView;
/// Size of the remote video frames (0 if unknown), for aspect-correct layout.
@property (nonatomic) CGSize remoteVideoSize;
@end

@interface SPCodecInfo : NSObject
@property (nonatomic, copy) NSString *codecId;
@property (nonatomic) NSInteger priority;
@end

@class SPSipEngine;

@protocol SPSipEngineDelegate <NSObject>
@optional
/// `account` is the key passed to -addOrUpdateAccount:key:error:.
- (void)sipEngine:(SPSipEngine *)engine registrationChanged:(SPRegistrationState)state account:(NSString *)account code:(NSInteger)code reason:(NSString *)reason;
- (void)sipEngine:(SPSipEngine *)engine incomingCall:(SPCallInfo *)call;
- (void)sipEngine:(SPSipEngine *)engine callChanged:(SPCallInfo *)call;
- (void)sipEngine:(SPSipEngine *)engine mediaChanged:(SPCallInfo *)call;
/// Video window created, resized or removed — re-fetch -videoViewForCall:.
- (void)sipEngine:(SPSipEngine *)engine videoChanged:(SPCallInfo *)call;
/// Local camera preview view (nil when stopped).
- (void)sipEngine:(SPSipEngine *)engine previewView:(nullable id)view size:(CGSize)size;
- (void)sipEngine:(SPSipEngine *)engine messageFrom:(NSString *)from name:(NSString *)name body:(NSString *)body contentType:(NSString *)contentType;
- (void)sipEngine:(SPSipEngine *)engine messageStatusTo:(NSString *)to token:(NSString *)token code:(NSInteger)code reason:(NSString *)reason;
- (void)sipEngine:(SPSipEngine *)engine mwiNew:(NSInteger)newMessages old:(NSInteger)oldMessages;
- (void)sipEngine:(SPSipEngine *)engine dtmfDigit:(NSString *)digit callId:(NSInteger)callId;
- (void)sipEngine:(SPSipEngine *)engine buddy:(NSString *)uri online:(BOOL)online status:(NSString *)status;
- (void)sipEngine:(SPSipEngine *)engine transferStatus:(NSInteger)callId code:(NSInteger)code reason:(NSString *)reason final:(BOOL)final;
- (void)sipEngine:(SPSipEngine *)engine log:(NSString *)line;
@end

@interface SPSipEngine : NSObject

+ (instancetype)shared;

@property (nonatomic, weak, nullable) id<SPSipEngineDelegate> delegate;
@property (nonatomic, readonly, getter=isRunning) BOOL running;

// Lifecycle (MicroSIP: PJCreate / PJDestroy)
- (BOOL)startWithConfig:(SPEngineConfig *)config error:(NSError **)error;
- (void)stop;
/// Hangs up, unregisters and destroys PJSUA on the engine queue (use at app exit).
- (void)shutdown:(void (NS_SWIFT_UI_ACTOR ^ _Nullable)(void))completion NS_SWIFT_DISABLE_ASYNC;

// Accounts (MicroSIP: PJAccountAdd / PJAccountDelete). MicroSIP keeps many accounts
// but registers one at a time; here every added account is registered at once.
- (void)addOrUpdateAccount:(SPAccountConfig *)account key:(NSString *)key completion:(void (NS_SWIFT_UI_ACTOR ^ _Nullable)(NSError * _Nullable error))completion NS_SWIFT_DISABLE_ASYNC;
- (void)removeAccountWithKey:(NSString *)key;
- (void)removeAllAccounts;
/// Account used for outgoing calls/messages when none is given.
@property (nonatomic, copy, nullable) NSString *defaultAccountKey;
- (void)refreshRegistration;
- (void)unregister;
- (NSString *)sipURIForNumber:(NSString *)number accountKey:(nullable NSString *)key;

// Calls
/// Completion blocks in this API always run on the main queue (main actor in Swift).
/// `completion` runs on the main queue with the PJSUA call id (or -1 and an error).
- (void)makeCall:(NSString *)destination headers:(nullable NSDictionary<NSString *, NSString *> *)headers accountKey:(nullable NSString *)key
           video:(BOOL)video completion:(void (NS_SWIFT_UI_ACTOR ^)(NSInteger callId, NSError * _Nullable error))completion NS_SWIFT_DISABLE_ASYNC;
- (BOOL)answerCall:(NSInteger)callId code:(NSInteger)code video:(BOOL)video;
- (BOOL)hangupCall:(NSInteger)callId code:(NSInteger)code;
/// Call forwarding (MicroSIP: forwarding/forwardingNumber) — answers with 302 and a Contact.
- (BOOL)redirectCall:(NSInteger)callId to:(NSString *)destination;
- (void)hangupAll;
- (BOOL)setHold:(BOOL)hold callId:(NSInteger)callId;
- (BOOL)sendDTMF:(NSString *)digits callId:(NSInteger)callId method:(SPDTMFMethod)method;
- (BOOL)transferCall:(NSInteger)callId to:(NSString *)destination;
- (BOOL)attendedTransferCall:(NSInteger)callId toCall:(NSInteger)otherCallId;
- (void)conferenceAll;

// Video
/// Starts / stops the local camera preview; the view arrives via -sipEngine:previewView:.
- (void)requestPreview:(BOOL)on;
- (void)stopPreview;
/// Starts/stops sending the camera; adds a video stream (re-INVITE) to an audio-only call.
- (BOOL)setVideoTransmit:(BOOL)on callId:(NSInteger)callId;
/// Front ↔ back camera (iOS) / next camera (macOS).
- (void)switchCameraForCall:(NSInteger)callId;
/// iOS device orientation, as pjmedia_orient (see PJSIP ipjsua sample).
- (void)setCaptureOrientation:(NSInteger)pjOrient;
@property (nonatomic, readonly) NSInteger videoDeviceCount;

/// One line of RTP/RTCP statistics per media (packets, loss, jitter, RTT), for the diagnostic log.
- (void)callStats:(NSInteger)callId completion:(void (NS_SWIFT_UI_ACTOR ^)(NSString *stats))completion NS_SWIFT_DISABLE_ASYNC;

// Audio
@property (nonatomic) BOOL microphoneMuted;
@property (nonatomic) BOOL speakerMuted;
@property (nonatomic) float microphoneLevel;  // 0..2, 1 = unity
@property (nonatomic) float speakerLevel;     // 0..2, 1 = unity
- (void)activateAudio;
- (void)deactivateAudio;
- (BOOL)startRecordingCall:(NSInteger)callId toFile:(NSString *)path;
- (void)stopRecordingCall:(NSInteger)callId;

// Messaging & presence
- (nullable NSString *)sendMessage:(NSString *)body to:(NSString *)destination accountKey:(nullable NSString *)key;
- (void)subscribeBuddy:(NSString *)destination;
- (void)unsubscribeBuddy:(NSString *)destination;
- (void)publishOnline:(BOOL)online;

// Network
- (void)handleNetworkChange;
/// Local UDP port the SIP stack is bound to (for direct IP calls).
@property (nonatomic, readonly) NSInteger localSIPPort;

// Codecs
- (void)availableAudioCodecs:(void (NS_SWIFT_UI_ACTOR ^)(NSArray<SPCodecInfo *> *codecs))completion NS_SWIFT_DISABLE_ASYNC;
- (void)applyAudioCodecOrder:(NSArray<NSString *> *)codecs;

@end

NS_ASSUME_NONNULL_END
