/* global config */
// Appended to the meeting's config.js (meet.yml): a portal's meetings under /meet/ on the portal's own host, signed in
// with the person's portal session through the gate.
if (location.pathname.startsWith('/meet/')) {
    // the XMPP connection, the sign-in and the code exchange stay on the portal's host; the bridge channel runs over
    // the media connection
    config.bosh = '/meet/http-bind';
    config.websocket = (location.protocol === 'https:' ? 'wss' : 'ws') + '://' + location.host + '/meet/xmpp-websocket';
    config.tokenAuthUrl = '/gate/v1/sign-in?return=portal&room={room}&state={state}'
        + '&code_challenge_method=S256&code_challenge={code_challenge}';
    config.tokenAuthInline = true;
    config.sso = {
        tokenService: location.host + '/gate/v1',
        clientId: 'meet'
    };
    config.bridgeChannel = Object.assign({}, config.bridgeChannel, { preferSctp: true });
    // the portal's session gives the token before the meeting connects; without one the person is a guest
    config.portalSessionToken = '/gate/v1/session-token';
    // the meetings page is for the portal's people: a person without a session signs in first
    config.portalSignInUrl = '/login?referenceUrl=%2Fmeet%2F';
    // the page after "Leave" of a recorded meeting has the gate save the recording into the portal
    config.portalRecordings = '/gate/v1/recordings';
    // a portal's meeting is entered by the portal's session or a moderator's leave, never by a password
    config.securityUi = Object.assign({}, config.securityUi, { disableLobbyPassword: true, enableLobbyLock: true });
} else if (location.host === 'meet-web:8000') {
    // the recorder (meet-recorder.yml) opens /<tenant>/<room> inside the Docker network
    config.bosh = '/' + subdir + 'http-bind';
    config.websocket = 'ws://' + location.host + '/' + subdir + 'xmpp-websocket';
}
