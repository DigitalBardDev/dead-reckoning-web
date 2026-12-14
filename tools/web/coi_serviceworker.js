/* Cross-Origin Isolation Service Worker for static hosts without custom HTTP headers. */
(function () {
  "use strict";

  if (typeof window === "undefined") {
    self.addEventListener("install", function () {
      self.skipWaiting();
    });

    self.addEventListener("activate", function (event) {
      event.waitUntil(self.clients.claim());
    });

    self.addEventListener("fetch", function (event) {
      var request = event.request;
      if (request.cache === "only-if-cached" && request.mode !== "same-origin") {
        return;
      }

      var reqUrl;
      try {
        reqUrl = new URL(request.url);
      } catch (_err) {
        return;
      }

      // Pass cross-origin requests (e.g. Supabase API) through untouched so COEP/CORP
      // headers are only injected on same-origin app assets.
      if (reqUrl.origin !== self.location.origin) {
        return;
      }

      event.respondWith(
        fetch(request)
          .then(function (response) {
            if (response.status === 0 || response.type === "opaque") {
              return response;
            }
            var headers = new Headers(response.headers);
            headers.set("Cross-Origin-Embedder-Policy", "require-corp");
            headers.set("Cross-Origin-Opener-Policy", "same-origin");
            headers.set("Cross-Origin-Resource-Policy", "same-origin");
            return new Response(response.body, {
              status: response.status,
              statusText: response.statusText,
              headers: headers,
            });
          })
          .catch(function (err) {
            console.error("[COI-SW] Fetch failed:", err);
            throw err;
          })
      );
    });
    return;
  }

  if (window.crossOriginIsolated) {
    try {
      window.sessionStorage.removeItem("dr_coi_reloaded");
    } catch (_err) {
      /* Ignore storage access errors in restricted browsing modes. */
    }
    return;
  }

  if (!window.isSecureContext || !("serviceWorker" in navigator)) {
    return;
  }

  // Skip registration when embedded inside a cross-origin iframe where
  // cross-origin isolation cannot be established by a nested service worker.
  var isCrossOriginIframe = false;
  try {
    if (window.self !== window.top && window.top.location.origin !== window.location.origin) {
      isCrossOriginIframe = true;
    }
  } catch (_err) {
    isCrossOriginIframe = true;
  }
  if (isCrossOriginIframe) {
    return;
  }

  var scriptEl = document.currentScript;
  var swUrl = scriptEl && scriptEl.src ? scriptEl.src : "./coi-serviceworker.js";

  var triggerSingleReload = function () {
    try {
      if (window.sessionStorage.getItem("dr_coi_reloaded") === "1") {
        return;
      }
      window.sessionStorage.setItem("dr_coi_reloaded", "1");
    } catch (_err) {
      /* Bail out cleanly if sessionStorage is unavailable to avoid infinite reloads. */
      return;
    }
    window.location.reload();
  };

  navigator.serviceWorker
    .register(swUrl, { scope: "./" })
    .then(function (registration) {
      registration.addEventListener("updatefound", function () {
        var installing = registration.installing;
        if (!installing) {
          return;
        }
        installing.addEventListener("statechange", function () {
          if (installing.state === "activated" && !window.crossOriginIsolated) {
            triggerSingleReload();
          }
        });
      });

      if (registration.active && !navigator.serviceWorker.controller) {
        triggerSingleReload();
      }
    })
    .catch(function (err) {
      console.error("[COI-SW] Service worker registration failed:", err);
    });
})();
