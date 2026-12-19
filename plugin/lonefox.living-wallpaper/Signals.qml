// Outside-world inputs for the living wallpaper: notifications, music and
// weather. Every watcher here is a single process (no shell pipelines), so
// stopping it can never orphan a child.

import QtQuick
import Quickshell
import Quickshell.Io

Item {
  id: sig

  property var host: null
  property string pluginDir: ""
  property string stateDir: ""      // lonefox.notifications' popup files
  property bool active: false
  property bool audioWanted: false
  property bool weatherWanted: false

  signal notification(int urgency)
  signal audioBeat(real strength)

  // ----------------------------------------------------------- notifications

  // lonefox.notifications writes one JSON file per on-screen popup, so a new
  // file in that directory is a new toast; its `urgency` picks the colour.
  property var recentFiles: ({})

  Process {
    id: notifyWatch
    command: ["inotifywait", "-mq", "-e", "create,moved_to", "--format", "%f", sig.stateDir]
    stdout: SplitParser {
      onRead: function(line) { sig.onPopupFile(String(line).trim()) }
    }
    onExited: if (sig.active) notifyRetry.restart()
  }

  Timer {
    id: notifyRetry
    interval: 3000
    onTriggered: if (sig.active) notifyWatch.running = true
  }

  onActiveChanged: notifyWatch.running = active
  Component.onCompleted: notifyWatch.running = active

  function onPopupFile(name) {
    if (!/\.json$/.test(name)) return
    var now = Date.now()
    if (recentFiles[name] && now - recentFiles[name] < 2000) return
    var r = {}
    for (var k in recentFiles) if (now - recentFiles[k] < 2000) r[k] = recentFiles[k]
    r[name] = now
    recentFiles = r
    urgencyProc.file = stateDir + "/" + name
    urgencyDelay.restart()
  }

  // The file can exist a moment before its contents do.
  Timer {
    id: urgencyDelay
    interval: 80
    onTriggered: if (!urgencyProc.running) urgencyProc.running = true
  }

  Process {
    id: urgencyProc
    property string file: ""
    command: ["jq", "-r", ".urgency // 1", file]
    stdout: StdioCollector {
      onStreamFinished: {
        var u = parseInt(text, 10)
        sig.notification(isNaN(u) ? 1 : u)
      }
    }
  }

  // ------------------------------------------------------------------- music

  // cava only runs while audio is playing AND some desktop is visible.
  property real audioLevel: 0
  property real bassAvg: 0
  property double lastBeatAt: 0
  readonly property bool audioRunning: cava.running

  Process {
    id: cava
    command: ["cava", "-p", sig.pluginDir + "/cava.conf"]
    stdout: SplitParser {
      onRead: function(line) { sig.onCavaFrame(String(line)) }
    }
  }

  onAudioWantedChanged: cava.running = audioWanted

  function onCavaFrame(line) {
    var vals = line.split(";").filter(function(v) { return v !== "" }).map(Number)
    if (vals.length < 2) return
    var bass = (vals[0] + vals[1]) / 200
    var sum = 0
    for (var i = 0; i < vals.length; i++) sum += vals[i]
    audioLevel = audioLevel * 0.8 + (sum / (vals.length * 100)) * 0.2
    var now = Date.now()
    if (bass > 0.2 && bass > bassAvg * 1.35 + 0.04 && now - lastBeatAt > 280) {
      lastBeatAt = now
      audioBeat(Math.min(1, bass * 1.2))
    }
    bassAvg = bassAvg * 0.92 + bass * 0.08
  }

  // ----------------------------------------------------------------- weather

  // Same place as Omarchy's own weather panel: the coordinates saved by
  // omarchy-weather-location, else that name geocoded, else the IP's area.
  // Conditions come from Open-Meteo as numbers — precipitation, cloud cover,
  // visibility, wind — rather than one condition code: wttr.in kept
  // answering 176 "patchy rain nearby", so the wallpaper rained under a
  // clear sky all day. Polled every 10 minutes (Open-Meteo updates every 15).
  //
  // `weather` is the last good reading, interpreted into 0..1 targets:
  //   { rain, snow, fog, clouds, storm, windX, windY, gust, code, tempC, at }
  // windX/windY: where the wind blows to on screen, assuming the camera
  // looks north (right = east, up the screen = away); ~1 = 40 km/h.
  property var weather: null
  property string weatherError: ""

  Process {
    id: weatherProc
    command: ["bash", "-c",
      "loc=\"$HOME/.local/state/omarchy/settings/weather.json\"; " +
      "lat=$(jq -r '.latitude // empty' \"$loc\" 2>/dev/null); lon=$(jq -r '.longitude // empty' \"$loc\" 2>/dev/null); " +
      "if [ -z \"$lat\" ] || [ -z \"$lon\" ]; then " +
      "  name=$(jq -r '.name // empty' \"$loc\" 2>/dev/null); " +
      "  if [ -n \"$name\" ]; then " +
      "    read -r lat lon < <(curl -fsS --max-time 6 \"https://geocoding-api.open-meteo.com/v1/search?count=1&name=$(jq -rn --arg n \"$name\" '$n|@uri')\" | jq -r '.results[0] | \"\\(.latitude) \\(.longitude)\"'); " +
      "  else " +
      "    read -r lat lon < <(curl -fsS --max-time 8 'https://wttr.in/?format=j1' | jq -r '.nearest_area[0] | \"\\(.latitude) \\(.longitude)\"'); " +
      "  fi; " +
      "fi; " +
      "[ -n \"$lat\" ] && [ -n \"$lon\" ] && [ \"$lat\" != null ] || { echo 'no location' >&2; exit 1; }; " +
      "curl -fsS --max-time 8 \"https://api.open-meteo.com/v1/forecast?latitude=$lat&longitude=$lon&timezone=auto" +
      "&current=weather_code,precipitation,snowfall,cloud_cover,visibility,wind_speed_10m,wind_direction_10m,wind_gusts_10m,temperature_2m\""]
    stdout: StdioCollector {
      onStreamFinished: sig.applyWeather(text)
    }
    stderr: StdioCollector {
      onStreamFinished: if (String(text).trim() !== "") sig.weatherError = String(text).trim()
    }
    onExited: function(exitCode) { if (exitCode !== 0) sig.weatherFailed() }
  }

  // A failed fetch retries after 30 s, doubling up to the normal 10 min;
  // a reading older than 3 hours (offline) is dropped rather than left
  // raining forever.
  property int weatherFailures: 0

  function weatherFailed() {
    weatherFailures++
    weatherRetry.interval = Math.min(600000, 30000 * Math.pow(2, weatherFailures - 1))
    if (weatherWanted) weatherRetry.restart()
  }

  Timer {
    id: weatherRetry
    onTriggered: sig.refreshWeather()
  }

  Timer {
    interval: 30 * 60 * 1000
    running: sig.weather !== null
    repeat: true
    onTriggered: {
      if (sig.weather && Date.now() - sig.weather.at > 3 * 3600 * 1000) {
        sig.weather = null
        console.log("[living-wallpaper] weather: last reading is over 3 h old, dropping it")
      }
    }
  }

  Timer {
    interval: 10 * 60 * 1000
    running: sig.weatherWanted
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!weatherProc.running) weatherProc.running = true
  }

  function refreshWeather() { if (!weatherProc.running) weatherProc.running = true }

  // WMO weather codes (Open-Meteo) -> how hard it rains or snows.
  readonly property var rainCodes: ({ 51: 0.2, 53: 0.3, 55: 0.4, 56: 0.3, 57: 0.4, 61: 0.4, 63: 0.65, 65: 0.9,
                                      66: 0.45, 67: 0.8, 80: 0.45, 81: 0.7, 82: 1.0, 95: 0.85, 96: 0.9, 99: 1.0 })
  readonly property var snowCodes: ({ 71: 0.35, 73: 0.6, 75: 0.9, 77: 0.3, 85: 0.5, 86: 0.85 })

  function applyWeather(raw) {
    if (String(raw || "").trim() === "") return            // failed fetch: onExited retries
    var data
    try { data = JSON.parse(String(raw)) } catch (err) { weatherError = "unreadable reply"; weatherFailed(); return }
    var c = data && data.current
    if (!c || c.weather_code === undefined) { weatherError = "no current conditions"; weatherFailed(); return }
    weatherFailures = 0

    var code = Number(c.weather_code)
    var tempC = Number(c.temperature_2m)
    // Both are sums over the last 15 minutes.
    var rate = (Number(c.precipitation) || 0) * 4                 // mm/h
    var level = Math.min(1, Math.log(1 + rate) / Math.log(13))   // 1 mm/h ~ .27, 3 ~ .54, 12+ = 1
    var rain = rainCodes[code] || 0
    var snow = snowCodes[code] || 0
    if ((Number(c.snowfall) || 0) > 0) snow = Math.max(snow, level, 0.3)
    else if (rate >= 0.1) rain = Math.max(rain, level)

    var vis = Number(c.visibility)
    var fog = code === 45 || code === 48 ? 0.85 : 0
    if (!isNaN(vis)) fog = Math.max(fog, Math.pow(Math.max(0, Math.min(1, (10000 - vis) / 9000)), 1.5) * 0.85)
    if (rain > 0 || snow > 0) fog *= 0.5                         // the precipitation brings its own haze

    var speed = Number(c.wind_speed_10m) || 0                     // km/h
    var dir = (Number(c.wind_direction_10m) || 0) * Math.PI / 180  // where it blows FROM
    var gusts = Number(c.wind_gusts_10m) || speed

    var next = {
      rain: rain, snow: snow, fog: fog,
      clouds: Math.max(0, Math.min(1, (Number(c.cloud_cover) || 0) / 100)),
      storm: code >= 95 ? 1 : (code === 82 ? 0.35 : 0),
      windX: -Math.sin(dir) * speed / 40,
      windY: -Math.cos(dir) * speed / 40,
      gust: Math.max(0, Math.min(1, (gusts - speed) / 30)),
      code: code, tempC: tempC, at: Date.now()
    }
    var old = weather
    weather = next
    weatherError = ""
    if (!old || old.code !== code || Math.abs(old.rain - rain) > 0.05 || Math.abs(old.clouds - next.clouds) > 0.2)
      console.log("[living-wallpaper] weather: code " + code + ", rain " + rain.toFixed(2) + ", snow " + snow.toFixed(2)
        + ", clouds " + next.clouds.toFixed(2) + ", fog " + fog.toFixed(2) + ", wind " + Math.round(speed) + " km/h")
  }
}
