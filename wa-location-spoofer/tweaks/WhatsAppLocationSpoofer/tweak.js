// WhatsApp Location Spoofer - a jinsb tweak for an app ("app" in package.json).
//
// It hooks the CLLocation getters so that WhatsApp reads the coordinates set in
// the tweak settings (jinsb > Tweaks tab). In jinsb, a hook runs only when the
// app calls the method on its main thread; calls on other threads get the real
// location.

function spoofedCoordinate() {
  if (!pref("enabled")) return null;
  const lat = parseFloat(String(pref("latitude") || "").trim());
  const lon = parseFloat(String(pref("longitude") || "").trim());
  if (!isFinite(lat) || !isFinite(lon) || lat < -90 || lat > 90 || lon < -180 || lon > 180) return null;
  return [lat, lon];   // CLLocationCoordinate2D as a flat array: [latitude, longitude]
}

let warned = false;
function currentSpoof() {
  const c = spoofedCoordinate();
  if (!c && pref("enabled") && !warned) {
    warned = true;
    log("latitude or longitude is not valid; using the real location");
  }
  return c;
}

// The coordinate of every CLLocation WhatsApp reads:
// [latitude, longitude], or the real value when spoofing is off or invalid.
hook("CLLocation", "coordinate", (self, orig) => {
  const c = currentSpoof();
  return c ? c : orig();
});

// A clean, valid reading so that static and live location updates are accepted.
hook("CLLocation", "horizontalAccuracy", (self, orig) => currentSpoof() ? 5.0 : orig());
hook("CLLocation", "verticalAccuracy", (self, orig) => currentSpoof() ? 5.0 : orig());
hook("CLLocation", "altitude", (self, orig) => currentSpoof() ? 10.0 : orig());

log("WhatsApp Location Spoofer loaded");
