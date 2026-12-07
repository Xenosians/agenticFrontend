(function () {
  // Over HTTPS the page and the API share one origin (a reverse proxy or
  // `tailscale serve` forwards /api and /socket to Phoenix). Plain local
  // development keeps calling the backend on its own loopback port.
  var backendBaseUrl = window.location.protocol === "https:"
    ? window.location.origin
    : "http://127.0.0.1:4000";
  window.AGENTIC_CONFIG = Object.freeze({
    backendBaseUrl: backendBaseUrl,
    pollIntervalMs: 1000,
    healthIntervalMs: 30000
  });
}());
