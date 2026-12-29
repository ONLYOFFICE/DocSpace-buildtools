/* What the config.js of Meet needs in the packages: added after that file and before custom-config.js of the Docker installation */
config.hosts = {
    domain: 'meet.jitsi',
    muc: 'muc.' + subdomain + 'meet.jitsi',
    anonymousdomain: 'guest.meet.jitsi',
    authdomain: 'meet.jitsi'
};
// Everyone after the tenth participant joins muted, as in the Docker image
config.startAudioMuted = 10;
config.startVideoMuted = 10;
