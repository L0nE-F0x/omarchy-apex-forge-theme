// apex-forge-keep
// Living wallpaper for the omarchy shell.
//
// Singularity City adds traffic and accretion light in a transparent, input-free
// layer. The systemd timer owns the day cycle. No full-screen shader panels,
// border writes, audio, weather, or event handlers run for this scene.
//
// Legacy themes draw a layer per screen (Panel.qml) on the Bottom layer — above the stock
// omarchy.background surface (Background layer), below every window — and
// runs four shader passes on it (shaders/, see Panel.qml): two soft ones at
// half resolution (atmosphere, light), the picture, and the falling weather.
// They redraw the whole wallpaper (graded, weathered, re-lit), so the stock
// renderer below only shows while this layer fades in after a wallpaper
// change; its transitions and upstream fixes keep working.
//
// A wallpaper animates only if its theme ships data for it:
//   <theme>/backgrounds/<stem>.png   the wallpaper (already shown by omarchy)
//   <theme>/living/<stem>.png        emission map (see living/bake.sh)
//   <theme>/living/<stem>-light.png  light map  } living/bake-scene.py
//   <theme>/living/scene.png|json    geometry   }
//   <theme>/living/living.json       reactor position, strengths, daylight,
//                                    sun, lightning targets, schedule, borders
// Anything else (other themes, user backgrounds) shows no overlay at all.
//
// What drives it (each can be turned off, see settings below):
//   desktop    workspace switch -> shockwave; window opened -> energy packet
//              out to it; window closed -> packet back to the reactor; click
//              -> shockwave; the cursor wakes nearby traces. This layer now
//              takes desktop clicks, so it keeps the stock double-click
//              background (left) and theme (right) pickers.
//   session    login and unlock -> surge; while locked the reactor powers down
//   system     CPU load -> heartbeat tempo and front speed; charging -> energy
//              flows inward; low battery -> brownouts; screen recording -> red
//              pulse; notifications -> flare (red when critical) — Signals.qml
//   music      cava, only while audio plays AND a desktop is visible
//   weather    live conditions from Open-Meteo at Omarchy's weather location:
//              a cloud deck and stars; rain in depth-sorted sheets lit by the
//              city, splashes on roofs, rings on the river, streets that stay
//              wet for minutes after; fog that pools between the towers; sun
//              rays through haze; lightning that lands behind the skyline or
//              on a spire and now and then feeds the reactor; settling snow.
//              Wind sets the slant of the rain and the drift of cloud and fog.
//   day cycle  in the last `blendMinutes` before a schedule boundary the next
//              wallpaper fades in over this one; at the boundary the real
//              wallpaper is switched underneath and the overlay hands over
//   borders    the active window border swells on each heartbeat
//
// Each screen pauses when windows cover its desktop: the clock drops to 4 Hz
// (bookkeeping only) and that screen's shaders stop receiving frames. On the
// Intel iGPU at 1920x1200 a visible desktop costs about what v2 did in fair
// weather (~3 ms a frame at 30 fps); rain and snow roughly double it while
// they fall.
//
// IPC (omarchy-shell living ...): see the IpcHandler below — weather modes,
// forced lightning, and `snapshot <file.png>` to render the live picture to a
// file even while windows cover the desktop.
//
// Settings, inline on this plugin's entry in ~/.config/omarchy/shell.json:
//   { "id": "lonefox.living-wallpaper",
//     "fps": 30, "intensity": 1.0, "mouse": true, "audio": true,
//     "weather": "auto",      // auto | off | clear | cloudy | overcast | drizzle | rain
//                             // | downpour | storm | snow | blizzard | fog | mist
//     "weatherStrength": 1.0, // scales every weather visual (0.5 = subtler)
//     "weatherFps": 48,       // frame rate of the rain/snow pass while it falls
//     "borderBeat": "ac",     // ac (only when plugged in) | always | off
//     "dayBlend": true, "events": true }

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland
import qs.Commons

Item {
  id: root

  // Injected by omarchy-shell.
  property var shell: null
  property var manifest: null

  readonly property string home: Quickshell.env("HOME")
  readonly property string pluginId: "lonefox.living-wallpaper"
  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property string stateCurrent: home + "/.local/state/omarchy/current"

  function log(msg) { console.log("[living-wallpaper] " + msg) }

  // ---------------------------------------------------------------- settings

  property int fps: 30
  property real intensity: 1.0
  property bool mouseEnabled: true
  property bool audioEnabled: true
  property string weatherMode: "auto"
  property real weatherStrength: 1.0
  property int weatherFps: 48
  property string borderMode: "ac"
  property bool dayBlendEnabled: true
  property bool eventsEnabled: true

  FileView {
    path: root.home + "/.config/omarchy/shell.json"
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.applySettings(text())
  }

  // An absent key means its default, so deleting one from shell.json takes
  // effect without a restart. The weather mode is only re-read when its key
  // changes, so an IPC override (`living weather storm`) survives unrelated
  // edits to shell.json.
  property string configuredWeather: ""

  function applySettings(raw) {
    var e = {}
    try {
      var cfg = JSON.parse(raw || "{}")
      var list = Array.isArray(cfg.plugins) ? cfg.plugins : []
      for (var i = 0; i < list.length; i++) if (list[i] && list[i].id === pluginId) { e = list[i]; break }
    } catch (err) {
      log("shell.json unreadable: " + err)
      return
    }
    fps = e.fps !== undefined ? Math.max(10, Math.min(60, parseInt(e.fps, 10) || 30)) : 30
    intensity = e.intensity !== undefined ? Math.max(0, Number(e.intensity) || 0) : 1.0
    mouseEnabled = e.mouse !== false
    audioEnabled = e.audio !== false
    weatherStrength = e.weatherStrength !== undefined ? Math.max(0, Math.min(2, Number(e.weatherStrength) || 0)) : 1.0
    weatherFps = e.weatherFps !== undefined ? Math.max(10, Math.min(60, parseInt(e.weatherFps, 10) || 48)) : 48
    borderMode = e.borderBeat === undefined ? "ac" : (e.borderBeat === false ? "off" : String(e.borderBeat))
    dayBlendEnabled = e.dayBlend !== false
    eventsEnabled = e.events !== false
    var w = e.weather === undefined ? "auto" : (e.weather === false ? "off" : String(e.weather))
    if (w !== configuredWeather) {
      configuredWeather = w
      weatherMode = w
    }
  }


  // ---------------------------------------------------------- wallpaper data

  property string background: ""
  readonly property string themeDir: background ? background.replace(/\/[^\/]*\/[^\/]*$/, "") : ""
  readonly property string livingDir: themeDir ? themeDir + "/living" : ""
  readonly property string bgDir: background ? background.replace(/\/[^\/]*$/, "") : ""
  property var specAll: null

  // Two slots so a handover never waits on a texture load: the incoming
  // wallpaper is already resident in the "next" slot when it becomes current.
  property string slotAStem: ""
  property string slotBStem: ""
  property bool curIsB: false
  readonly property string curStem: curIsB ? slotBStem : slotAStem
  readonly property string nextStem: curIsB ? slotAStem : slotBStem
  readonly property var specCur: specFor(curStem)
  readonly property var specNext: specFor(nextStem)
  property real blend: 0
  property bool handoff: false
  property int resetSerial: 0

  readonly property bool city: !!specAll && specAll.renderer === "singularity-city"
  readonly property bool harbor: city && intensity > 0 && !Style.reduceMotion
    && Array.isArray(specAll.backgrounds) && specAll.backgrounds.includes(background.split("/").pop())
  readonly property bool active: !city && specCur !== null && intensity > 0
  readonly property bool watching: active || harbor

  function stemOf(path) { return String(path || "").replace(/^.*\//, "").replace(/\.[^.]*$/, "") }

  function specFor(s) {
    if (!specAll || !s || !specAll[s]) return null
    var base = specAll.defaults || {}
    var e = specAll[s]
    var m = {}
    for (var k in base) m[k] = base[k]
    for (var k2 in e) m[k2] = e[k2]
    return m
  }

  // `omarchy theme bg set` swaps the symlink with no IPC we can hear, so
  // watch its directory: the overlay must follow within a frame or two, or
  // the old map glows over the new picture.
  Process {
    id: bgWatch
    running: true
    command: ["inotifywait", "-mq", "-e", "create,moved_to,delete,attrib", "--format", "%f", root.stateCurrent]
    stdout: SplitParser {
      onRead: function(line) { if (String(line).trim() === "background") root.readBackground() }
    }
    onExited: restartWatch.restart()
  }

  Timer {
    id: restartWatch
    interval: 2000
    onTriggered: { bgWatch.running = true; root.readBackground() }
  }

  Process {
    id: readlinkProc
    command: ["readlink", "-f", root.stateCurrent + "/background"]
    stdout: StdioCollector {
      onStreamFinished: root.setBackground(String(text || "").trim())
    }
  }

  function readBackground() {
    if (readlinkProc.running) readAgain.restart()
    else readlinkProc.running = true
  }

  Timer {
    id: readAgain
    interval: 50
    onTriggered: root.readBackground()
  }

  Component.onCompleted: readBackground()

  function setBackground(path) {
    if (!path || path === background) return
    var newStem = stemOf(path)
    var sameTheme = background !== "" && path.replace(/\/[^\/]*\/[^\/]*$/, "") === themeDir
    background = path

    // The day cycle (or the timer service) switched to the wallpaper that is
    // already fully faded in on top: let the stock 420 ms reveal finish
    // underneath, then swap roles. Nothing on screen changes.
    if (sameTheme && newStem !== "" && newStem === nextStem && blend > 0.5) {
      handoff = true
      blend = 1
      handoffTimer.restart()
      return
    }

    handoff = false
    handoffTimer.stop()
    curIsB = false
    slotBStem = ""
    slotAStem = newStem
    blend = 0
    resetSerial++
    if (specFor(newStem)) log("animating " + newStem)
  }

  Timer {
    id: handoffTimer
    interval: 700
    onTriggered: {
      root.curIsB = !root.curIsB
      if (root.curIsB) root.slotAStem = ""
      else root.slotBStem = ""
      root.blend = 0
      root.handoff = false
      root.log("handed over to " + root.curStem)
    }
  }

  FileView {
    id: specFile
    path: root.livingDir ? root.livingDir + "/living.json" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        root.specAll = JSON.parse(text() || "{}")
        if (root.specFor(root.curStem)) root.log("animating " + root.curStem)
      } catch (err) {
        root.log("living.json unreadable: " + err)
        root.specAll = null
      }
    }
    onLoadFailed: root.specAll = null
  }

  // Geometry facts from bake-scene.py: the ground plane, the ridge line and
  // the depth at each lightning target.
  property var sceneInfo: null

  FileView {
    path: root.active ? root.livingDir + "/scene.json" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try { root.sceneInfo = JSON.parse(text() || "{}") }
      catch (err) { root.log("scene.json unreadable: " + err); root.sceneInfo = null }
    }
    onLoadFailed: root.sceneInfo = null
  }

  // --------------------------------------------------------------- day cycle

  Process {
    id: switchProc
    property string target: ""
    command: ["omarchy", "theme", "bg", "set", target]
  }
  property double lastSwitchAt: 0

  function scheduleList() {
    var sch = specAll && specAll.schedule
    if (!sch) return []
    var out = []
    for (var k in sch) {
      var parts = String(k).split(":")
      out.push({ m: parseInt(parts[0], 10) * 60 + parseInt(parts[1] || "0", 10), stem: String(sch[k]) })
    }
    out.sort(function(a, b) { return a.m - b.m })
    return out
  }

  function dayState(now) {
    var list = scheduleList()
    if (list.length < 2) return null
    var m = now.getHours() * 60 + now.getMinutes() + now.getSeconds() / 60 + now.getMilliseconds() / 60000
    var idx = list.length - 1
    for (var i = 0; i < list.length; i++) if (list[i].m <= m) idx = i
    var nxt = list[(idx + 1) % list.length]
    var prev = list[(idx - 1 + list.length) % list.length]
    var until = nxt.m - m
    if (until <= 0) until += 1440
    return { phase: list[idx].stem, next: nxt.stem, prev: prev.stem, until: until,
             since: (m - list[idx].m + 1440) % 1440 }
  }

  function setNext(s) {
    if (curIsB) { if (slotAStem !== s) slotAStem = s }
    else if (slotBStem !== s) slotBStem = s
  }

  function dayCheck() {
    if (handoff) { blend = 1; return }
    var ds = dayBlendEnabled && active ? dayState(new Date()) : null
    if (blendOverride >= 0 && ds) {
      setNext(ds.next)
      blend = Math.min(1, blendOverride)
      return
    }
    var win = specAll && specAll.blendMinutes ? Math.max(1, Number(specAll.blendMinutes)) : 45
    if (ds && curStem === ds.phase && ds.until <= win) {
      setNext(ds.next)
      var x = 1 - ds.until / win
      blend = x * x * (3 - 2 * x)
      return
    }
    if (ds && curStem === ds.prev && nextStem === ds.phase && ds.since < 5) {
      // Boundary crossed while fully blended: switch the real wallpaper
      // underneath; setBackground() completes the handover.
      blend = 1
      var now = Date.now()
      if (!switchProc.running && now - lastSwitchAt > 20000) {
        lastSwitchAt = now
        switchProc.target = bgDir + "/" + ds.phase + ".png"
        switchProc.running = true
        log("day cycle: switching to " + ds.phase)
      }
      return
    }
    // Off schedule (a wallpaper picked by hand) or outside a blend window.
    setNext("")
    blend = 0
  }

  // ---------------------------------------------------------------- coverage

  property var exposed: ({})
  readonly property bool anyExposed: {
    for (var k in exposed) if (exposed[k]) return true
    return false
  }
  property bool locked: false
  property bool recording: false
  property bool audioPlaying: false
  property real cpuLoad: 0
  property var cpuPrev: null
  property int batteryCapacity: 100
  property string batteryStatus: ""
  readonly property bool onBattery: batteryStatus === "Discharging"

  property var knownWindows: null
  property var lastWorkspace: ({})

  // One process per probe for everything polled: Hyprland state, recording,
  // audio, CPU and battery.
  Process {
    id: probe
    command: root.harbor ? ["bash", "-c", "hyprctl -j monitors; echo '@@'; hyprctl -j clients"] : ["bash", "-c",
      "hyprctl -j monitors; echo '@@'; hyprctl -j clients; echo '@@'; " +
      "pgrep -f '^gpu-screen-recorder' >/dev/null && echo rec || echo idle; echo '@@'; " +
      "pactl list sinks short 2>/dev/null | grep -c RUNNING; echo '@@'; " +
      "head -1 /proc/stat; echo '@@'; " +
      "for b in /sys/class/power_supply/BAT*; do [ -r \"$b/capacity\" ] && echo \"$(cat \"$b/capacity\") $(cat \"$b/status\")\"; break; done; echo"]
    stdout: StdioCollector {
      onStreamFinished: root.applyProbe(text)
    }
  }

  function refreshProbe() {
    if (!probe.running) probe.running = true
  }

  Timer {
    id: probeDebounce
    interval: 120
    onTriggered: root.refreshProbe()
  }

  // Floating drags and resizes emit no event, and neither does unlocking.
  Timer {
    interval: root.locked ? 1000 : 3000
    running: root.watching
    repeat: true
    triggeredOnStart: true
    onTriggered: root.refreshProbe()
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (root.watching) probeDebounce.restart()
    }
  }

  function applyProbe(raw) {
    var parts = String(raw || "").split("\n@@\n")
    if (parts.length < 2) return
    var monitors, clients
    try { monitors = JSON.parse(parts[0]); clients = JSON.parse(parts[1]) } catch (err) { return }

    if (active && parts.length >= 6) {
      recording = parts[2].trim() === "rec"
      audioPlaying = (parseInt(parts[3], 10) || 0) > 0
      applyCpu(parts[4])
      var bat = parts[5].trim().split(/\s+/)
      if (bat.length >= 2) { batteryCapacity = parseInt(bat[0], 10) || 0; batteryStatus = bat[1] }
    }

    // Hyprland has no lock flag, but a held session lock blocks every
    // monitor from going solitary (same test as omarchy-hyprland-session-locked).
    var nowLocked = false
    for (var i = 0; i < monitors.length; i++) {
      var blockers = monitors[i].solitaryBlockedBy || []
      if (blockers.indexOf("LOCK") !== -1) nowLocked = true
    }
    if (locked && !nowLocked) pushEvent("*", 4, -1, -1, 1.0)
    if (locked !== nowLocked) log(nowLocked ? "locked" : "unlocked")
    locked = nowLocked

    var byId = {}
    var geo = {}
    var next = {}
    for (var j = 0; j < monitors.length; j++) {
      var m = monitors[j]
      byId[m.id] = m
      var rotated = m.transform % 2 === 1
      geo[m.name] = { x: m.x, y: m.y,
                      w: (rotated ? m.height : m.width) / m.scale,
                      h: (rotated ? m.width : m.height) / m.scale }
      next[m.name] = !nowLocked && m.dpmsStatus !== false && !desktopCovered(m, geo[m.name], clients)

      var ws = m.activeWorkspace ? m.activeWorkspace.id : -1
      if (lastWorkspace[m.name] !== undefined && lastWorkspace[m.name] !== ws) pushEvent(m.name, 1, -1, -1, 1.0)
      lastWorkspace[m.name] = ws
    }
    if (active) diffWindows(clients, byId, geo)

    var changed = false
    for (var k in next) if (exposed[k] !== next[k]) changed = true
    for (var k2 in exposed) if (!(k2 in next)) changed = true
    if (changed) {
      exposed = next
      log("desktop visible: " + JSON.stringify(next))
    }
  }

  function applyCpu(line) {
    var f = String(line || "").trim().split(/\s+/).slice(1, 9).map(function(v) { return Number(v) || 0 })
    if (f.length < 8) return
    var idle = f[3] + f[4]
    var total = f.reduce(function(a, b) { return a + b }, 0)
    if (cpuPrev) {
      var dt = total - cpuPrev.total
      if (dt > 0) cpuLoad = cpuLoad * 0.5 + Math.max(0, Math.min(1, 1 - (idle - cpuPrev.idle) / dt)) * 0.5
    }
    cpuPrev = { idle: idle, total: total }
  }

  function desktopCovered(m, g, clients) {
    var res = m.reserved || [0, 0, 0, 0]   // left, top, right, bottom
    var x0 = g.x + res[0], y0 = g.y + res[1]
    var x1 = g.x + g.w - res[2], y1 = g.y + g.h - res[3]

    var ws = [m.activeWorkspace ? m.activeWorkspace.id : -1]
    if (m.specialWorkspace && m.specialWorkspace.id) ws.push(m.specialWorkspace.id)

    var rects = []
    for (var i = 0; i < clients.length; i++) {
      var c = clients[i]
      if (!c.mapped || c.hidden || c.monitor !== m.id) continue
      if (ws.indexOf(c.workspace ? c.workspace.id : -2) === -1) continue
      if (c.fullscreen > 0) return true   // maximized or fullscreen
      rects.push([c.at[0], c.at[1], c.at[0] + c.size[0], c.at[1] + c.size[1]])
    }
    if (rects.length === 0) return false

    // Sample a grid; tiled layouts leave only gaps, which round to "covered".
    var cols = 48, rows = 30, open = 0
    for (var r = 0; r < rows; r++) {
      var py = y0 + (r + 0.5) * (y1 - y0) / rows
      for (var col = 0; col < cols; col++) {
        var px = x0 + (col + 0.5) * (x1 - x0) / cols
        var hit = false
        for (var j = 0; j < rects.length && !hit; j++) {
          var b = rects[j]
          hit = px >= b[0] && px < b[2] && py >= b[1] && py < b[3]
        }
        if (!hit) open++
      }
    }
    return open / (cols * rows) < 0.04
  }

  // Window open/close from successive client lists: a packet flies out to a
  // new window's centre, and back to the reactor from a closed one.
  function diffWindows(clients, byId, geo) {
    var seen = {}
    for (var i = 0; i < clients.length; i++) {
      var c = clients[i]
      var m = byId[c.monitor]
      if (!m || !c.mapped) continue
      var g = geo[m.name]
      seen[c.address] = {
        mon: m.name,
        x: (c.at[0] + c.size[0] / 2 - g.x) / g.w,
        y: (c.at[1] + c.size[1] / 2 - g.y) / g.h,
        visible: !!(m.activeWorkspace && c.workspace && c.workspace.id === m.activeWorkspace.id)
      }
    }
    var any = false
    for (var v in seen) if (seen[v].visible) any = true
    windowOnScreen = any
    if (knownWindows !== null) {
      for (var a in seen) {
        if (!(a in knownWindows) && seen[a].visible) pushEvent(seen[a].mon, 2, seen[a].x, seen[a].y, 1.0)
      }
      for (var b in knownWindows) {
        var w = knownWindows[b]
        if (!(b in seen) && w.visible) pushEvent(w.mon, 3, w.x, w.y, 0.6)
      }
    }
    knownWindows = seen
  }

  // ------------------------------------------------------------------ events

  // { mon: name | "*", kind, x, y (screen uv; x < 0 = the reactor), at, s,
  //   img: x, y are image uv (a lightning target), not screen uv }
  // Kinds are documented on eventLight() in the shader.
  property var events: []

  function pushEvent(mon, kind, x, y, s, img) {
    if (!active) return
    if (!eventsEnabled && kind !== 4) return
    var list = events.slice()
    list.push({ mon: mon, kind: kind, x: x, y: y, at: Date.now(), s: s, img: !!img })
    while (list.length > 8) list.shift()
    events = list
  }

  // ----------------------------------------------------------------- signals

  property real beat: 0
  property real flare: 0
  property color flareColor: "#FCA311"

  Signals {
    id: signals
    host: root
    pluginDir: root.pluginDir
    stateDir: root.home + "/.local/state/omarchy/notifications"
    active: root.active
    audioWanted: root.active && root.audioEnabled && root.anyExposed && root.audioPlaying
    // Fetched for the forced presets too: they keep the real wind.
    weatherWanted: root.active && root.weatherMode !== "off"

    onNotification: function(urgency) {
      root.flare = Math.max(root.flare, urgency >= 2 ? 1.0 : (urgency === 0 ? 0.45 : 0.8))
      root.flareColor = urgency >= 2 ? "#FF4D6D" : "#FCA311"
      root.pushEvent("*", 1, -1, -1, urgency >= 2 ? 0.9 : 0.5)
    }
    onAudioBeat: function(strength) {
      root.beat = Math.max(root.beat, strength)
    }
  }

  // ------------------------------------------------------------------- clock

  // Everything time-varying is integrated here, so the shader never sees a
  // jump when tempo, flow direction or power changes.
  property real clockTime: 0
  property real heartPhase: 0
  property real flowPhase: 0
  property real inward: 0
  property real falter: 0
  property real power: 1
  property real heart: 0
  property real dim: 1
  property real level: 0
  property real recLevel: 0
  property real rain: 0
  property real snow: 0
  property real fog: 0
  property real clouds: 0
  property real storm: 0
  property real gust: 0
  property real windX: 0
  property real windY: 0
  property real wet: 0
  property real snowCover: 0
  property real driftX: 0
  property real driftY: 0
  property int frame: 0
  property double lastTick: 0

  // Forced modes; anything a preset leaves out is zero. Wind always comes
  // from the live reading when there is one.
  readonly property var weatherPresets: ({
    clear:    { clouds: 0.05 },
    cloudy:   { clouds: 0.5 },
    overcast: { clouds: 1.0 },
    drizzle:  { rain: 0.25, clouds: 0.9 },
    rain:     { rain: 0.6, clouds: 1.0, gust: 0.2 },
    downpour: { rain: 1.0, clouds: 1.0, gust: 0.5 },
    storm:    { rain: 0.9, clouds: 1.0, storm: 1.0, gust: 0.8 },
    snow:     { snow: 0.6, clouds: 1.0 },
    blizzard: { snow: 1.0, clouds: 1.0, fog: 0.3, gust: 1.0 },
    fog:      { fog: 0.85, clouds: 0.4 },
    mist:     { fog: 0.4, clouds: 0.2 }
  })

  readonly property var weatherTarget: {
    var live = signals.weather
    var t = { rain: 0, snow: 0, fog: 0, clouds: 0, storm: 0, gust: 0,
              windX: live ? live.windX : -0.3, windY: live ? live.windY : 0.15 }
    var src = weatherMode === "auto" ? live : weatherPresets[weatherMode]
    if (src) for (var k in t) if (k !== "windX" && k !== "windY" && src[k] !== undefined) t[k] = Number(src[k]) || 0
    return t
  }

  // ---------------------------------------------------------------- lightning

  // A strike is 2-4 return strokes 50-150 ms apart, each a sharp flash that
  // dies in ~50 ms. Most land on the mountains behind the skyline, a quarter
  // stay inside the cloud (sheet lightning: a flash, no channel), and one in
  // five hits a spire — whose charge then runs down the grid to the reactor —
  // or the reactor itself, which surges.
  property real lightning: 0
  property var bolt: [0.5, 0.5, -1, 0]    // top x, end x, end y (< 0: no channel), seed; image uv
  property real boltDepth: 0.2           // depth code of the strike (scene.json depthAt)
  property var currentStrike: null
  property double nextStrike: 0

  function ridgeAt(r, x) {
    var f = Math.max(0, Math.min(1, x)) * (r.length - 1), i = Math.floor(f)
    return i >= r.length - 1 ? r[r.length - 1] : r[i] + (r[i + 1] - r[i]) * (f - i)
  }

  function startStrike(now, kind) {
    var targets = specCur && specCur.strikes ? specCur.strikes : []
    var r = Math.random()
    if (!kind) kind = r < 0.2 && targets.length ? "target" : (r < 0.45 ? "sheet" : "distant")
    var x = 0.5, y = 0.16, depth = 0.17, target = null
    if (kind === "target" || kind === "reactor") {
      target = kind === "reactor" || targets.length === 0 ? targets[targets.length - 1]
             : targets[Math.floor(Math.random() * targets.length)]
      if (!target) return
      x = target[0]; y = target[1]
      var key = Number(x).toFixed(3) + "," + Number(y).toFixed(3)
      var known = sceneInfo && sceneInfo.depthAt ? sceneInfo.depthAt[key] : undefined
      depth = known !== undefined ? Number(known) + 0.03 : 0.95
    } else {
      // Along the mountains, never where a tower cuts the ridge.
      var ridge = sceneInfo && sceneInfo.ridge ? sceneInfo.ridge : null
      for (var tries = 0; tries < 8; tries++) {
        x = 0.06 + Math.random() * 0.88
        y = ridge ? ridgeAt(ridge, x) : 0.16
        if (y > 0.12) break
      }
      y += 0.005 + Math.random() * 0.04
    }
    var strokes = [[0, kind === "sheet" ? 0.55 : 1.0]]
    var at = 0
    var n = 2 + Math.floor(Math.random() * 3)
    for (var i = 1; i < n; i++) {
      at += 0.05 + Math.random() * 0.1
      strokes.push([at, (kind === "sheet" ? 0.3 : 0.45) + Math.random() * 0.5])
    }
    bolt = [x + (Math.random() - 0.5) * 0.12, x, kind === "sheet" ? -1 : y, Math.random() * 100]
    boltDepth = depth
    var reactor = target !== null && target === targets[targets.length - 1]
    currentStrike = { at: now, strokes: strokes, kind: kind, x: x, y: y,
                      feeds: target !== null, reactor: reactor, fed: false }
  }

  function lightningTick(now) {
    if (!currentStrike) {
      if (storm < 0.3) { lightning = 0; nextStrike = 0; return }
      if (now >= nextStrike) {
        if (nextStrike > 0) startStrike(now, null)
        nextStrike = now + (5000 + Math.random() * 13000) / Math.max(0.6, storm)
      }
      if (!currentStrike) { lightning = 0; return }
    }
    var st = currentStrike
    var t = (now - st.at) / 1000
    var env = 0
    for (var i = 0; i < st.strokes.length; i++) {
      var since = t - st.strokes[i][0]
      if (since >= 0) env += st.strokes[i][1] * Math.exp(-since / 0.055)
    }
    lightning = Math.min(1.2, env)
    if (st.feeds && !st.fed && t > 0.08) {
      st.fed = true
      if (st.reactor) pushEvent("*", 4, -1, -1, 1.0)
      else pushEvent("*", 3, st.x, st.y, 0.9, true)
    }
    if (t > st.strokes[st.strokes.length - 1][0] + 0.5) {
      currentStrike = null
      lightning = 0
    }
  }

  // The clock runs at `fps`, or `weatherFps` while rain, snow or lightning
  // is in the air. Panel.qml redraws the weather pass every tick, the
  // picture only at `fps` (mainDue; every tick during a lightning flash) and
  // the atmosphere at ~15 Hz (atmosDue).
  readonly property bool precipitating: rain > 0.03 || snow > 0.03 || currentStrike !== null
  readonly property int tickRate: precipitating ? Math.max(fps, weatherFps) : fps
  readonly property int mainEvery: Math.max(1, Math.round(tickRate / fps))
  readonly property int atmosEvery: Math.max(1, Math.round(tickRate / 15))
  property bool mainDue: true
  property bool atmosDue: true

  Timer {
    id: clock
    interval: root.anyExposed ? Math.round(1000 / root.tickRate) : 250
    running: root.active
    repeat: true
    onRunningChanged: root.lastTick = 0
    onTriggered: root.tick()
  }

  property bool wasActive: false
  onActiveChanged: {
    if (active && !wasActive) pushEvent("*", 4, -1, -1, 1.0)   // login surge
    if (!active) borderRestore()
    wasActive = active
  }

  function approach(v, target, rate, dt) { return v + (target - v) * Math.min(1, rate * dt) }

  // Smooth 1-D value noise, 0..1, for per-frame flicker.
  function noise1(x) {
    function h(i) { var v = Math.sin(i * 127.1 + 311.7) * 43758.5453; return v - Math.floor(v) }
    var i = Math.floor(x), f = x - i
    return h(i) + (h(i + 1) - h(i)) * f * f * (3 - 2 * f)
  }

  function tick() {
    var now = Date.now()
    var dt = lastTick ? Math.min(0.25, (now - lastTick) / 1000) : 0
    lastTick = now
    clockTime = (now % 3600000) / 1000

    // Low battery: tempo sags and beats get skipped.
    falter = approach(falter, onBattery ? Math.max(0, Math.min(1, (16 - batteryCapacity) / 11)) : 0, 0.5, dt)
    inward = approach(inward, batteryStatus === "Charging" ? 1 : 0, 0.6, dt)

    var tempo = (1 + 1.3 * cpuLoad) * (1 - 0.3 * falter)
    var prevHeart = heartPhase
    var h = heartPhase + dt * tempo
    if (h >= 3.6) {
      h -= 3.6
      if (falter > 0 && Math.random() < falter * 0.5) h = -1.2 * falter
    }
    heartPhase = h
    borderBeat(prevHeart, h)

    flowPhase += dt * 0.62 * (1 + 1.6 * cpuLoad) * (1 - 2 * inward)
    if (flowPhase > 1000) flowPhase -= 1000
    if (flowPhase < -1000) flowPhase += 1000

    power = approach(power, locked ? 0.15 : 1, locked ? 1.5 : 0.8, dt)
    // Reactor heartbeat: lub-dub, with a low flicker that quickens while
    // recording; a music beat lands on top. Brownouts on low battery drop
    // the whole grid out in stutters, and the lock dims it.
    var lub = Math.exp(-Math.pow((heartPhase - 0.25) * 7, 2)) + 0.6 * Math.exp(-Math.pow((heartPhase - 0.62) * 7, 2))
    heart = (0.25 + lub + beat * 1.2) * (0.85 + 0.15 * noise1(clockTime * (5 + recLevel * 6)))
    dim = (1 - (falter > 0 && noise1(clockTime * 2.5 + 7) > 0.62 ? falter * 0.7 : 0)) * power
    beat *= Math.exp(-dt * 5)
    level = approach(level, signals.audioRunning ? signals.audioLevel : 0, 4, dt)
    flare = Math.max(0, flare - dt / 2.2)
    recLevel = approach(recLevel, recording ? 1 : 0, 2, dt)

    // Weather eases in over ~10 s (cloud and fog slower); streets soak up
    // within half a minute of rain and take ten minutes to dry; snow settles
    // over a few minutes and melts slower still.
    var wt = weatherTarget
    rain = approach(rain, wt.rain, 0.12, dt)
    snow = approach(snow, wt.snow, 0.12, dt)
    fog = approach(fog, wt.fog, 0.07, dt)
    clouds = approach(clouds, wt.clouds, 0.07, dt)
    storm = approach(storm, wt.storm, 0.12, dt)
    gust = approach(gust, wt.gust, 0.12, dt)
    windX = approach(windX, wt.windX, 0.2, dt)
    windY = approach(windY, wt.windY, 0.2, dt)
    wet = rain > 0.05 ? Math.min(1, wet + dt * rain * 0.06) : Math.max(0, wet - dt / 600)
    snowCover = snow > 0.05 ? Math.min(1, snowCover + dt * snow * 0.008) : Math.max(0, snowCover - dt / 900)
    // Cloud and fog travel, wrapped where the shader's noise repeats.
    driftX = (driftX + windX * dt * 0.02 + 1024) % 1024
    driftY = (driftY + windY * dt * 0.02 + 1024) % 1024
    lightningTick(now)

    if (events.length && now - events[0].at > 5000) {
      events = events.filter(function(e) { return now - e.at <= 5000 })
    }

    dayCheck()
    mainDue = lightning > 0 || frame % mainEvery === 0
    atmosDue = frame % atmosEvery === 0
    frame++
  }

  // ----------------------------------------------------------------- borders

  // Swell the active border on each lub and settle it after the dub;
  // Hyprland's own border animation does the easing between the two.
  property bool borderBright: false
  // Each swell keeps Hyprland repainting for its ~0.5 s border animation
  // (measured: ~4% of a core on top of baseline), hence AC-only by default
  // and nothing at all while no window is on screen.
  property bool windowOnScreen: false
  readonly property bool borderAllowed: active && !locked && borderMode !== "off"
    && (borderMode === "always" || !onBattery) && windowOnScreen

  onBorderAllowedChanged: if (!borderAllowed) borderRestore()

  function crossed(prev, cur, at) {
    return prev <= cur ? (prev < at && cur >= at) : (prev < at || cur >= at)
  }

  function borderBeat(prev, cur) {
    if (!borderAllowed) return
    // Hold the swell through the whole lub-dub (~0.8 s at rest) so it reaches
    // full brightness on a 2 px border before easing back.
    if (crossed(prev, cur, 0.15)) borderSet(true)
    else if (crossed(prev, cur, 0.95)) borderSet(false)
  }

  function borderColors(bright) {
    var b = specAll && specAll.border ? specAll.border : {}
    if (!bright) return b.base || ["rgba(ff6b35ee)", "rgba(fca311ee)"]
    if (recording) return b.recording || ["rgba(ff4d6dff)", "rgba(ff8a5cff)"]
    return b.beat || ["rgba(ff8a5cff)", "rgba(ffc24dff)"]
  }

  function borderSet(bright) {
    var b = specAll && specAll.border ? specAll.border : {}
    var lua = "hl.config({ general = { col = { active_border = { colors = { \""
      + borderColors(bright).join("\", \"") + "\" }, angle = " + (Number(b.angle) || 45) + " } } } })"
    Quickshell.execDetached(["hyprctl", "eval", lua])
    borderBright = bright
  }

  function borderRestore() {
    if (borderBright) borderSet(false)
  }

  Component.onDestruction: borderRestore()

  // --------------------------------------------------------------------- ipc

  // omarchy-shell living <fn> [arg] — demos and quick overrides:
  //   surge | shockwave | notify <0|1|2> | beat | blend <0..1 | -1 = schedule>
  //   weather <auto|off|clear|cloudy|overcast|drizzle|rain|downpour|storm|snow|blizzard|fog|mist>
  //   strike | strikeAt <distant|sheet|target|reactor> | status
  //   snapshot <file.png>   render the live picture to a file, even while
  //                         windows cover the desktop
  property real blendOverride: -1

  function r2(v) { return Math.round(v * 100) / 100 }

  IpcHandler {
    target: "living"

    function surge(): void { root.pushEvent("*", 4, -1, -1, 1.0) }
    function shockwave(): void { root.pushEvent("*", 1, -1, -1, 1.0) }
    function notify(urgency: int): void { signals.notification(urgency) }
    function beat(): void { root.beat = 1 }
    function weather(mode: string): void {
      root.weatherMode = mode
      if (mode !== "off") signals.refreshWeather()
    }
    function strike(): void { root.startStrike(Date.now(), null) }
    function snapshot(path: string): string {
      if (root.harbor && harborPanels.instances.length) {
        harborPanels.instances[0].snapshot(path)
        return "rendering Singularity City to " + path
      }
      var p = null
      for (var i = 0; i < panels.instances.length; i++) if (panels.instances[i].visible) { p = panels.instances[i]; break }
      if (!p) return "no animated screen"
      p.snapshot(path, function(ok) { root.log("snapshot " + path + (ok ? " written" : " FAILED")) })
      return "rendering " + p.screenName + " to " + path
    }
    function strikeAt(kind: string): void { root.startStrike(Date.now(), kind) }
    function blend(value: real): void { root.blendOverride = value }
    function status(): string {
      if (root.city) return JSON.stringify({
        active: root.harbor, renderer: "singularity-city", background: root.curStem,
        exposed: root.exposed, locked: root.locked, reducedMotion: Style.reduceMotion,
        border: { allowed: false }, weather: { mode: "off" }, events: []
      })
      return JSON.stringify({
        active: root.active, background: root.curStem, next: root.nextStem, blend: root.blend,
        exposed: root.exposed, locked: root.locked, cpu: Math.round(root.cpuLoad * 100) / 100,
        battery: root.batteryCapacity + " " + root.batteryStatus, recording: root.recording,
        audio: { playing: root.audioPlaying, cava: signals.audioRunning, level: Math.round(root.level * 100) / 100 },
        weather: {
          mode: root.weatherMode, live: signals.weather, error: signals.weatherError || undefined,
          now: { rain: root.r2(root.rain), snow: root.r2(root.snow), fog: root.r2(root.fog), clouds: root.r2(root.clouds), storm: root.r2(root.storm),
                 wet: root.r2(root.wet), snowCover: root.r2(root.snowCover), wind: [root.r2(root.windX), root.r2(root.windY)], gust: root.r2(root.gust) }
        },
        border: { allowed: root.borderAllowed, mode: root.borderMode },
        events: root.events.map(function(e) { return e.kind + "@" + e.mon })
      })
    }
  }

  // ------------------------------------------------------- desktop pickers

  // Same commands omarchy.background runs on a desktop double-click.
  Process {
    id: bgPickProc
    command: ["bash", "-c", "background=$(omarchy-theme-bg-switcher); [[ -n $background ]] && omarchy-theme-bg-set \"$background\""]
  }

  Process {
    id: themePickProc
    command: ["bash", "-c", "theme=$(omarchy-theme-switcher); [[ -n $theme ]] && omarchy-theme-set \"$theme\" >/dev/null 2>&1 &"]
  }

  function openSelector() { if (!bgPickProc.running) bgPickProc.running = true }
  function openThemeSwitcher() { if (!themePickProc.running) themePickProc.running = true }

  // ----------------------------------------------------------------- surface

  Variants {
    id: panels
    model: root.active ? Quickshell.screens : []

    Panel {
      svc: root
    }
  }

  Variants {
    id: harborPanels
    model: root.harbor ? Quickshell.screens : []

    PanelWindow {
      id: surface
      required property var modelData
      screen: modelData
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      exclusionMode: ExclusionMode.Ignore
      mask: Region {}
      WlrLayershell.namespace: "lonefox-singularity-city"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

      Harbor {
        id: traffic
        anchors.fill: parent
        phase: root.curStem
        wallpaper: "file://" + root.background
        playing: root.exposed[surface.modelData.name] === true && !root.locked
        fps: Math.min(30, root.fps)
      }

      // Only the offscreen snapshot paints a full copy of the background.
      function snapshot(path) {
        capture.output = path
        capture.active = true
      }
      Loader {
        id: capture
        // Keep the copy outside the panel. A hidden ancestor prevents
        // Qt Quick from preparing the shader for the first grabToImage.
        x: parent.width
        width: parent.width
        height: parent.height
        active: false
        property string output
        sourceComponent: Image {
          source: "file://" + root.background
          fillMode: Image.PreserveAspectCrop
          asynchronous: true
          Harbor {
            anchors.fill: parent
            phase: root.curStem
            wallpaper: traffic.wallpaper
            seconds: traffic.seconds
          }
          onStatusChanged: {
            if (status === Image.Error) capture.active = false
            if (status === Image.Ready) save.start()
          }
          Timer {
            id: save
            interval: 120
            onTriggered: {
              if (!capture.item.grabToImage(function(result) {
                root.log("snapshot " + (result.saveToFile(capture.output) ? "saved" : "failed"))
                capture.active = false
              })) capture.active = false
            }
          }
        }
      }
    }
  }
}
