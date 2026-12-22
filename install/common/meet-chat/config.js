/* The settings docker-jitsi-meet stable-11509 gives the web interface with the values of install/docker/meet.yml; custom-config.js is added after them */
var config = {};
config.hosts = {};
config.hosts.domain = 'meet.jitsi';
var subdir = '<!--# echo var="subdir" default="" -->';
var subdomain = '<!--# echo var="subdomain" default="" -->';
if (subdir.startsWith('<!--')) {
    subdir = '';
}
if (subdomain) {
    subdomain = subdomain.substring(0,subdomain.length-1).split('.').join('_').toLowerCase() + '.';
}
config.hosts.muc = 'muc.' + subdomain + 'meet.jitsi';
config.hosts.anonymousdomain = 'guest.meet.jitsi';
config.hosts.authdomain = 'meet.jitsi';
config.bosh = 'https://localhost/' + subdir + 'http-bind';
config.websocket = 'wss://localhost/' + subdir + 'xmpp-websocket';
config.bridgeChannel = {
    preferSctp: true
};
config.resolution = 720;
config.constraints = {
    video: {
        height: { ideal: 720, max: 720, min: 180 },
        width: { ideal: 1280, max: 1280, min: 320},
    }
};
config.startVideoMuted = 10;
config.startWithVideoMuted = false;
config.flags = {
    sourceNameSignaling: true,
    sendMultipleVideoStreams: true,
    receiveMultipleVideoStreams: true
};
config.enableNoAudioDetection = true;
config.enableTalkWhileMuted = false;
config.disableAP = false;
config.disableAGC = false;
config.audioQuality = {
    enableAdvancedAudioSettings: true,
    stereo: false
};
config.startAudioOnly = false;
config.startAudioMuted = 10;
config.startWithAudioMuted = false;
config.startSilent = false;
config.enableOpusRed = false;
config.disableAudioLevels = false;
config.enableNoisyMicDetection = true;
config.enableIceRestart = false;
config.enableIceRestartOnNetworkChange = false;
config.p2p = {
    enabled: true,
    codecPreferenceOrder: ["AV1", "VP9", "VP8", "H264"],
    mobileCodecPreferenceOrder: ["H264", "VP8", "VP9", "AV1"]
};
config.hideAddRoomButton = false;
config.localRecording = {
    disable: false,
    notifyAllParticipants: false,
    disableSelfRecording: false
};
config.analytics = {};
config.enableCalendarIntegration = false;
config.prejoinConfig = {
    enabled: true,
    hideDisplayName: false
};
config.welcomePage = {
    disabled: false
};
config.enableClosePage = false;
config.requireDisplayName = false;
config.disableProfile = false;
config.roomPasswordNumberOfDigits = false;
config.disableThirdPartyRequests = false;
config.transcription = {
    enabled: false,
    disableClosedCaptions: true,
    translationLanguages: [],
    translationLanguagesHead: ['en'],
    useAppLanguage: true,
    preferredLanguage: 'en-US',
    disableStartForAll: false,
    autoCaptionOnRecord: false,
};
config.audioTranslation = {
    enabled: false,
    duckedVolume: 0.15
};
config.deploymentInfo = {};
config.disableDeepLinking = false;
config.videoQuality = {};
config.videoQuality.codecPreferenceOrder = ["AV1", "VP9", "VP8", "H264"];
config.videoQuality.mobileCodecPreferenceOrder = ["VP8", "VP9", "H264", "AV1"];
config.videoQuality.enableAdaptiveMode = true;
config.videoQuality.av1 = {};
config.videoQuality.av1.maxBitratesVideo = {};
config.videoQuality.h264 = {};
config.videoQuality.h264.maxBitratesVideo = {};
config.videoQuality.vp8 = {};
config.videoQuality.vp8.maxBitratesVideo = {};
config.videoQuality.vp9 = {};
config.videoQuality.vp9.maxBitratesVideo = {};
config.disableReactions = false;
config.disablePolls = false;
config.remoteVideoMenu = {
    disabled: false,
    disableKick: false,
    disableGrantModerator: false,
    disablePrivateChat: false
};
config.e2eping = {
    enabled: false
};
config.virtualBackground = {
    enableV2: true
};
config.whiteboard = {
    enabled: false,
};
config.testing = {
    disableAV1DecodeForFF: true,
    enableCodecSelectionAPI: true
};
