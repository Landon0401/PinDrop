# PinDrop WA Location Spoofer (jinsb source)

A WhatsApp location spoofer for [jinsb](https://github.com/34306/jinsb). It is a
jinsb source: a JavaScript tweak for the WhatsApp app.

## Files

    wa-location-spoofer/
      source.json                         source name for `tools/make_source.py`
      tweaks/WhatsAppLocationSpoofer/
        package.json                      tweak info, target app, settings
        tweak.js                          the tweak (hooks CLLocation)
      repo.json                           built source (served to jinsb)
      packages/…json                      built package (script + settings)

`repo.json` and `packages/` are made from the source folder with
[jinsb's tools/make_source.py](https://github.com/34306/jinsb/blob/main/tools/make_source.py):

    python3 make_source.py wa-location-spoofer -o wa-location-spoofer

Run it again after you change `tweak.js` or `package.json`, then push.

## Install in jinsb

1. Open jinsb and go to the **Sources** tab.
2. Add this address (the `main` branch must hold these files):

       https://raw.githubusercontent.com/Landon0401/PinDrop/main/wa-location-spoofer/repo.json

3. Open the source and install **WhatsApp Location Spoofer**.
4. Go to the **Tweaks** tab, open **WhatsApp Location Spoofer**, and choose a
   location.
5. Run **Inject** on the **Log** tab, then open the **Apps** tab, select
   **WhatsApp**, and tap **Inject**.
6. Open WhatsApp and share a location or start a live location. WhatsApp reads
   the coordinates from the settings.

Turn **Spoof location** off to use the real location again. The tweak lasts
until WhatsApp is closed. Inject the app again after a restart.

## Settings

- **Spoof location**: on or off.
- **Location source**: where the coordinates come from.
  - *Latitude and longitude*: the two text fields below, for example
    `19.0760` and `72.8777`.
  - *Saved place*: one of the cities in the **Saved place** list.
  - *Maps link*: paste a Google Maps or Apple Maps link that contains the
    coordinates, for example
    `https://www.google.com/maps/@19.0760,72.8777,15z` or
    `https://maps.apple.com/?ll=19.0760,72.8777`. You can also type
    `latitude, longitude` here. Short links such as `maps.app.goo.gl` do not
    hold the coordinates: open the link first and copy the full address.
- **Accuracy (metres)**: the accuracy that the fake location reports.
- **Altitude (metres)**: the altitude that the fake location reports.
- **Random offset (metres)**: moves the point by up to this many metres. The
  offset is picked once, so the point stays steady.

WhatsApp also sees a speed of 0 m/s and an invalid course (the phone is still).

## Limits

- jinsb runs a hook only when the app calls the method on its main thread.
  Calls on other threads get the real location. CoreLocation usually delivers
  updates on the queue the app used to start them (normally the main queue),
  so the spoof usually works. It is not guaranteed for every WhatsApp version.
- jinsb sources are JavaScript tweaks. They do not load `.dylib` files, and the
  JavaScript API can not pass blocks or targets to the app. jinsb also has no
  map setting type, so the tweak can not show a map view in the jinsb app.
  Use a saved place or a Maps link instead.
- `tweak.js` hooks `coordinate`, `horizontalAccuracy`, `verticalAccuracy`,
  `altitude`, `speed` and `course` on `CLLocation`. `timestamp` is not changed:
  fresh locations from CoreLocation already have the current time.
