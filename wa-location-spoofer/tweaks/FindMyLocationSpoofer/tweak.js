// Location Spoofer - a jinsb tweak for an app ("app" in package.json).
//
// It hooks the CLLocation getters so that the app reads the location set in
// the tweak settings (jinsb > Tweaks tab). In jinsb, a hook runs only when the
// app calls the method on its main thread; calls on other threads get the real
// location.
//
// The settings are read once and kept in `cfg`. The hooks only read `cfg`, so
// a hook does no parsing and no setting lookup on each call. `onPrefs` and
// `onSwitch` read the settings again.
//
// Only coordinate, horizontalAccuracy, verticalAccuracy and altitude are
// hooked. Version 1.1.0 also hooked speed and course; that crashed WhatsApp
// on a real phone, so those two hooks are removed.
//
// Version 1.2.0 adds a small panel inside the app (a floating PinDrop button).
// It sets the same settings as the jinsb Tweaks tab through setPref(). The
// panel uses no blocks, because jinsb cannot pass a block from a script.

// Saved places: the choice labels in package.json must match these names.
var PLACES = {
  "Mumbai, India": [19.0760, 72.8777],
  "Delhi, India": [28.6139, 77.2090],
  "Bengaluru, India": [12.9716, 77.5946],
  "London, UK": [51.5074, -0.1278],
  "New York, USA": [40.7128, -74.0060],
  "Los Angeles, USA": [34.0522, -118.2437],
  "Dubai, UAE": [25.2048, 55.2708],
  "Paris, France": [48.8566, 2.3522],
  "Berlin, Germany": [52.5200, 13.4050],
  "Tokyo, Japan": [35.6762, 139.6503],
  "Singapore": [1.3521, 103.8198],
  "Sydney, Australia": [-33.8688, 151.2093],
  "Sao Paulo, Brazil": [-23.5505, -46.6333],
  "Moscow, Russia": [55.7558, 37.6173],
  "Toronto, Canada": [43.6532, -79.3832]
};

function valid(lat, lon) {
  return isFinite(lat) && isFinite(lon) && lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180;
}

function parseCoordinates(a, b) {
  var lat = parseFloat(String(a == null ? "" : a).trim());
  var lon = parseFloat(String(b == null ? "" : b).trim());
  return valid(lat, lon) ? [lat, lon] : null;
}

// Read coordinates from a Google Maps link, an Apple Maps link, a geo: link,
// or plain "lat, lon" text. Returns [lat, lon] or null.
function parseMapsLink(input) {
  var s = String(input == null ? "" : input).trim();
  if (!s) return null;
  try { s = decodeURIComponent(s.replace(/\+/g, " ")); } catch (e) {}
  var patterns = [
    /!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/,                                        // google place pin (exact point)
    /@\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/,                                  // google.com/maps/@lat,lon,15z
    /[?&](?:ll|q|query|center|sll|daddr|destination|coordinate)=(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/, // apple ?ll=, google ?q=, ?query=
    /\/maps\/(?:place|search)\/(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/,            // google /maps/place/lat,lon
    /geo:\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)/,                               // geo:lat,lon
    /^\s*(-?\d+(?:\.\d+)?)\s*[,\s]\s*(-?\d+(?:\.\d+)?)\s*$/                           // plain "lat, lon"
  ];
  for (var i = 0; i < patterns.length; i++) {
    var m = patterns[i].exec(s);
    if (m) {
      var c = parseCoordinates(m[1], m[2]);
      if (c) return c;
    }
  }
  return null;
}

var seenWarnings = {};
function warnOnce(msg) {
  if (seenWarnings[msg]) return;
  seenWarnings[msg] = true;
  try { log(msg); } catch (e) {}
}

function baseCoordinate() {
  var mode = String(pref("mode") || "Latitude and longitude");
  if (mode === "Saved place") {
    var name = String(pref("place") || "");
    var p = PLACES[name];
    if (p) return [p[0], p[1]];
    warnOnce("saved place is not known; using the real location");
    return null;
  }
  if (mode === "Maps link") {
    var raw = String(pref("mapsLink") || "");
    if (!raw.trim()) { warnOnce("maps link is empty; using the real location"); return null; }
    var c = parseMapsLink(raw);
    if (c) return c;
    warnOnce("no coordinates found in the maps link. Paste a link that has @latitude,longitude or ?ll= in it, or type 'latitude, longitude'. Short links do not contain coordinates; open the link first and copy the full address");
    return null;
  }
  var d = parseCoordinates(pref("latitude"), pref("longitude"));
  if (d) return d;
  warnOnce("latitude or longitude is not valid; using the real location");
  return null;
}

// A random offset in metres, chosen once for the session (or when the size changes),
// so the fake position stays steady and does not look like an exact known point.
var jitterRadius = -1, jitterDLat = 0, jitterDLon = 0;
function jitter(base, radius) {
  if (!(radius > 0)) return base;
  if (radius !== jitterRadius) {
    jitterRadius = radius;
    var dist = Math.sqrt(Math.random()) * radius;
    var angle = Math.random() * Math.PI * 2;
    jitterDLat = (dist * Math.cos(angle)) / 111320;
    var cos = Math.cos(base[0] * Math.PI / 180);
    jitterDLon = (dist * Math.sin(angle)) / (111320 * Math.max(0.01, Math.abs(cos)));
  }
  var lat = base[0] + jitterDLat, lon = base[1] + jitterDLon;
  if (lat > 90) lat = 90; if (lat < -90) lat = -90;
  if (lon > 180) lon -= 360; if (lon < -180) lon += 360;
  return [lat, lon];
}

// What the hooks use. coord is [latitude, longitude] or null (use the real location).
var cfg = { coord: null, acc: 5, alt: 10 };

function readConfig() {
  cfg.coord = null;
  try {
    if (!pref("enabled")) return;
    var base = baseCoordinate();
    if (!base) return;
    var radius = Number(pref("jitter"));
    if (!(radius > 0)) radius = 0;
    var c = jitter(base, radius);
    if (!valid(c[0], c[1])) return;
    var a = Number(pref("accuracy"));
    if (!isFinite(a) || a <= 0) a = 5;
    var al = Number(pref("altitude"));
    if (!isFinite(al)) al = 10;
    cfg.coord = c;
    cfg.acc = a;
    cfg.alt = al;
  } catch (e) {
    cfg.coord = null;
    warnOnce("settings could not be read; using the real location");
  }
}

readConfig();
if (typeof onPrefs === "function") onPrefs(function () {
  readConfig();
  refreshStatus();
});
if (typeof onSwitch === "function") {
  onSwitch(function (on) {
    if (on) readConfig();
    else cfg.coord = null;
    if (ui) {
      try {
        ui.button.setHidden_(!on);
        if (!on) setPanelOpen(false);
      } catch (e) {}
    }
    refreshStatus();
  });
}

// The coordinate of every CLLocation the app reads:
// [latitude, longitude], or the real value when spoofing is off or invalid.
hook("CLLocation", "coordinate", function (self, orig) {
  return cfg.coord ? [cfg.coord[0], cfg.coord[1]] : orig();
});

// A clean, valid reading so that static and live location updates are accepted.
hook("CLLocation", "horizontalAccuracy", function (self, orig) {
  return cfg.coord ? cfg.acc : orig();
});
hook("CLLocation", "verticalAccuracy", function (self, orig) {
  return cfg.coord ? cfg.acc : orig();
});
hook("CLLocation", "altitude", function (self, orig) {
  return cfg.coord ? cfg.alt : orig();
});

// ---------------- in-app panel ----------------
// A floating PinDrop button and a small panel inside the app. The panel sets
// a saved place, typed latitude and longitude, or a maps link, and can turn
// spoofing off. All panel work is in try/catch so that a panel problem cannot
// stop the app.

var ui = null;
var PLACE_NAMES = Object.keys(PLACES);

function makeLabel(frame, size, bold, color) {
  var label = cls("UILabel").alloc().initWithFrame_(frame);
  label.setText_("");
  label.setFont_(bold ? cls("UIFont").boldSystemFontOfSize_(size) : cls("UIFont").systemFontOfSize_(size));
  label.setTextColor_(color);
  label.setNumberOfLines_(2);
  return label;
}

function makeButton(frame, title, bg, fg, size, font) {
  var button = cls("UIButton").buttonWithType_(0);
  button.setFrame_(frame);
  button.setTitle_forState_(title, 0);
  button.setTitleColor_forState_(fg, 0);
  button.setBackgroundColor_(bg);
  button.layer().setCornerRadius_(8);
  button.layer().setMasksToBounds_(true);
  try {
    button.titleLabel().setFont_(font || cls("UIFont").systemFontOfSize_(size || 14));
  } catch (e) {}
  return button;
}

function setMessage(text) {
  if (!ui) return;
  try {
    ui.msg.setText_(text || "");
    ui.msg.setHidden_(!text);
  } catch (e) {}
}

function refreshStatus() {
  if (!ui) return;
  try {
    if (cfg.coord) {
      ui.status.setText_("Fake location: " + cfg.coord[0].toFixed(4) + ", " + cfg.coord[1].toFixed(4));
    } else {
      ui.status.setText_("Using real location");
    }
  } catch (e) {}
}

function setSavedOpen(open) {
  if (!ui) return;
  ui.savedOpen = !!open;
  try {
    ui.saved.setHidden_(!ui.savedOpen);
    ui.panel.setFrame_([8, 50, ui.panelW, ui.savedOpen ? 356 : 182]);
  } catch (e) {}
}

function setPanelOpen(open) {
  if (!ui) return;
  try {
    if (!open) setSavedOpen(false);
    ui.panel.setHidden_(!open);
    if (open) refreshStatus();
  } catch (e) {}
}

function applyTyped() {
  if (!ui) return;
  var raw = String(ui.field.text() || "");
  var c = parseMapsLink(raw);
  if (!c) {
    setMessage("Not a valid location. Type lat, lon or paste a full maps link.");
    return;
  }
  setPref("mode", "Latitude and longitude");
  setPref("latitude", String(c[0]));
  setPref("longitude", String(c[1]));
  setPref("enabled", true);
  try { ui.field.setText_(c[0] + ", " + c[1]); } catch (e) {}
  setMessage("Location set.");
  refreshStatus();
}

function choosePlace(index) {
  var name = PLACE_NAMES[index];
  if (!name) return;
  setPref("mode", "Saved place");
  setPref("place", name);
  setPref("enabled", true);
  setMessage("Saved place: " + name);
  refreshStatus();
}

function useReal() {
  setPref("enabled", false);
  setMessage("Using the real location.");
  refreshStatus();
}

function buildUI() {
  var appClass = cls("UIApplication");
  if (!appClass) return null;
  var app = appClass.sharedApplication();
  if (!app) return null;
  var win = app.keyWindow();
  if (!win) {
    var ws = app.windows();
    if (ws && ws.length) win = ws[ws.length - 1];
  }
  if (!win) return null;
  var bounds = win.bounds();
  var W = Number(bounds[2]);
  if (!(W > 0)) return null;

  var white = cls("UIColor").whiteColor();
  var black = cls("UIColor").blackColor();
  var clear = cls("UIColor").clearColor();
  var blue = cls("UIColor").colorWithRed_green_blue_alpha_(0.0, 0.48, 1.0, 1.0);
  var dark = cls("UIColor").colorWithRed_green_blue_alpha_(0.10, 0.10, 0.12, 0.96);
  var gray = cls("UIColor").colorWithRed_green_blue_alpha_(0.30, 0.30, 0.34, 1.0);
  var soft = cls("UIColor").colorWithRed_green_blue_alpha_(1.0, 1.0, 1.0, 0.75);
  var orange = cls("UIColor").colorWithRed_green_blue_alpha_(1.0, 0.72, 0.25, 1.0);
  var fieldBg = cls("UIColor").colorWithRed_green_blue_alpha_(1.0, 1.0, 1.0, 0.95);
  var rowBg = cls("UIColor").colorWithRed_green_blue_alpha_(0.22, 0.22, 0.26, 1.0);

  var panelW = W - 16;

  // A class of its own for the button taps. UIButton sends a message to its
  // target, so no block is needed.
  var ctrl = newClass("PinDropLocationController", "NSObject", {
    "pdToggle:": ["v@:@", function (self, orig, sender) { if (ui) setPanelOpen(ui.panel.isHidden()); }],
    "pdSet:": ["v@:@", function (self, orig, sender) { applyTyped(); }],
    "pdSaved:": ["v@:@", function (self, orig, sender) { if (ui) setSavedOpen(!ui.savedOpen); }],
    "pdReal:": ["v@:@", function (self, orig, sender) { useReal(); }],
    "pdClose:": ["v@:@", function (self, orig, sender) { setPanelOpen(false); }],
    "pdPlace:": ["v@:@", function (self, orig, sender) { choosePlace(Number(sender.tag())); }]
  });
  ctrl = ctrl.alloc().init();
  ctrl.retain();

  var button = makeButton([W - 138, 54, 130, 38], "\ud83d\udccd PinDrop", dark, white, 14);
  button.addTarget_action_forControlEvents_(ctrl, "pdToggle:", 64);
  win.addSubview_(button);

  var panel = cls("UIView").alloc().initWithFrame_([8, 50, panelW, 182]);
  panel.setBackgroundColor_(dark);
  panel.layer().setCornerRadius_(14);
  panel.layer().setMasksToBounds_(true);
  panel.setHidden_(true);
  win.addSubview_(panel);

  var title = makeLabel([16, 10, panelW - 32, 22], 16, true, white);
  title.setText_("PinDrop");
  panel.addSubview_(title);

  var status = makeLabel([16, 31, panelW - 32, 18], 12, false, soft);
  status.setText_("Using real location");
  panel.addSubview_(status);

  var field = cls("UITextField").alloc().initWithFrame_([16, 54, panelW - 32, 36]);
  field.setPlaceholder_("Paste a maps link or type lat, lon");
  field.setBackgroundColor_(fieldBg);
  field.setTextColor_(black);
  field.setFont_(cls("UIFont").systemFontOfSize_(14));
  field.setBorderStyle_(3);
  field.layer().setCornerRadius_(8);
  field.setAutocorrectionType_(1);
  field.setAutocapitalizationType_(0);
  field.setKeyboardType_(0);
  field.setReturnKeyType_(9);
  field.setClearButtonMode_(1);
  panel.addSubview_(field);

  var rowY = 98, bh = 34, gap = 6;
  var bw = Math.floor((panelW - 32 - gap * 3) / 4);
  var btnSet = makeButton([16, rowY, bw, bh], "Set", blue, white);
  btnSet.addTarget_action_forControlEvents_(ctrl, "pdSet:", 64);
  panel.addSubview_(btnSet);
  var btnSaved = makeButton([16 + (bw + gap), rowY, bw, bh], "Saved", gray, white);
  btnSaved.addTarget_action_forControlEvents_(ctrl, "pdSaved:", 64);
  panel.addSubview_(btnSaved);
  var btnReal = makeButton([16 + 2 * (bw + gap), rowY, bw, bh], "Real", gray, white);
  btnReal.addTarget_action_forControlEvents_(ctrl, "pdReal:", 64);
  panel.addSubview_(btnReal);
  var btnClose = makeButton([16 + 3 * (bw + gap), rowY, bw, bh], "Close", gray, white);
  btnClose.addTarget_action_forControlEvents_(ctrl, "pdClose:", 64);
  panel.addSubview_(btnClose);

  var msg = makeLabel([16, 136, panelW - 32, 36], 11, false, orange);
  msg.setHidden_(true);
  panel.addSubview_(msg);

  var saved = cls("UIScrollView").alloc().initWithFrame_([0, 178, panelW, 170]);
  saved.setBackgroundColor_(clear);
  saved.setShowsVerticalScrollIndicator_(true);
  saved.setHidden_(true);
  panel.addSubview_(saved);

  var rowH = 32, rowGap = 4, rowW = panelW - 32;
  for (var i = 0; i < PLACE_NAMES.length; i++) {
    var row = makeButton([16, 4 + i * (rowH + rowGap), rowW, rowH], PLACE_NAMES[i], rowBg, white, 13);
    row.setTag_(i);
    row.addTarget_action_forControlEvents_(ctrl, "pdPlace:", 64);
    saved.addSubview_(row);
  }
  saved.setContentSize_([panelW, 8 + PLACE_NAMES.length * (rowH + rowGap)]);

  ui = {
    win: win,
    ctrl: ctrl,
    button: button,
    panel: panel,
    status: status,
    field: field,
    msg: msg,
    saved: saved,
    savedOpen: false,
    panelW: panelW
  };
  return ui;
}

// The app's window may not be ready when the tweak starts: try again a few
// times, one second apart.
function ensureUI(tries) {
  try {
    if (!ui) buildUI();
    if (ui) refreshStatus();
  } catch (e) {
    try { log("PinDrop panel failed: " + e); } catch (x) {}
    ui = null;
  }
  if (!ui && (tries === undefined || tries > 0)) {
    after(1, function () { ensureUI(tries === undefined ? 8 : tries - 1); });
  }
}

if (!pref("enabled")) { /* panel still shows: the user may turn it on there */ }
ensureUI(8);

log("PinDrop Location Spoofer loaded");
