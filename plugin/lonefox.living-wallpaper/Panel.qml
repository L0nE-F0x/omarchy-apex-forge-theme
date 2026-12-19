// One living-wallpaper surface per screen; all state lives in Service.qml.
//
// Four shader passes, each fed only when it is due (Service.qml decides):
//   atmosFx    half resolution: cloud and fog noise, sun rays — about 15 Hz
//   lightFx    half resolution: energy fronts, heartbeat, flaring lights,
//              cursor, desktop events — at `fps`
//   fx         the picture itself — at `fps`; cached as a layer while the
//              weather pass runs faster on top, so it isn't redrawn per frame
//   wx         rain, snow, the lightning channel — at `weatherFps`, and not
//              drawn at all in fair weather
// The two half-resolution passes are what keep the full-resolution ones
// small enough for the GPU to run them at full SIMD width.
// Uniforms are only copied while this screen's desktop is visible: a
// covered screen keeps its last frame and renders nothing.

import QtQuick
import Quickshell
import Quickshell.Wayland

PanelWindow {
  id: panel

  required property var modelData
  property var svc: null

  readonly property string screenName: modelData ? modelData.name : ""
  readonly property bool exposed: svc !== null && svc.exposed[screenName] === true

  screen: modelData
  visible: svc !== null && svc.active
  anchors { top: true; bottom: true; left: true; right: true }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  // With the mouse features off this layer must not take desktop input, so
  // clicks fall through to omarchy.background as before.
  mask: svc !== null && svc.mouseEnabled ? null : noInput

  WlrLayershell.namespace: "lonefox-living-wallpaper"
  WlrLayershell.layer: WlrLayer.Bottom
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  Region { id: noInput }

  // ---------------------------------------------------------------- textures

  function emUrl(s) { return s && svc ? "file://" + svc.livingDir + "/" + s + ".png" : "" }
  function lightUrl(s) { return s && svc ? "file://" + svc.livingDir + "/" + s + "-light.png" : "" }
  function wallUrl(s) { return s && svc ? "file://" + svc.bgDir + "/" + s + ".png" : "" }

  // Two slots (see Service.qml), each with its wallpaper, emission map and
  // light map, plus the geometry the four wallpapers share.
  Image { id: emA; source: panel.emUrl(panel.svc ? panel.svc.slotAStem : ""); asynchronous: true; cache: false; visible: false }
  Image { id: emB; source: panel.emUrl(panel.svc ? panel.svc.slotBStem : ""); asynchronous: true; cache: false; visible: false }
  Image { id: wallA; source: panel.wallUrl(panel.svc ? panel.svc.slotAStem : ""); asynchronous: true; cache: false; visible: false }
  Image { id: wallB; source: panel.wallUrl(panel.svc ? panel.svc.slotBStem : ""); asynchronous: true; cache: false; visible: false }
  Image { id: lightA; source: panel.lightUrl(panel.svc ? panel.svc.slotAStem : ""); asynchronous: true; cache: false; visible: false }
  Image { id: lightB; source: panel.lightUrl(panel.svc ? panel.svc.slotBStem : ""); asynchronous: true; cache: false; visible: false }
  Image { id: sceneMap; source: panel.svc && panel.svc.livingDir ? "file://" + panel.svc.livingDir + "/scene.png" : ""; asynchronous: true; cache: false; visible: false }

  readonly property Item curEm: svc && svc.curIsB ? emB : emA
  readonly property Item nextEm: svc && svc.curIsB ? emA : emB
  readonly property Item curWall: svc && svc.curIsB ? wallB : wallA
  readonly property Item nextWall: svc && svc.curIsB ? wallA : wallB
  readonly property Item curLight: svc && svc.curIsB ? lightB : lightA
  readonly property Item nextLight: svc && svc.curIsB ? lightA : lightB
  // This layer paints the whole picture, so nothing shows until every map
  // of the current wallpaper is resident.
  readonly property bool curReady: curEm.status === Image.Ready && curWall.status === Image.Ready
    && curLight.status === Image.Ready && sceneMap.status === Image.Ready
  readonly property bool nextReady: nextEm.status === Image.Ready && nextWall.status === Image.Ready
    && nextLight.status === Image.Ready

  // ------------------------------------------------------------------- fades

  // Fade in after the stock 420 ms reveal finishes; drop out at once on a
  // fresh wallpaper so the old map never sits over the new picture. A
  // day-cycle handover is not a reset and does not fade.
  property real fade: 0

  SequentialAnimation {
    id: fadeIn
    PauseAnimation { duration: 450 }
    NumberAnimation { target: panel; property: "fade"; to: 1; duration: 1400; easing.type: Easing.InOutQuad }
  }

  function maybeFadeIn() {
    if (curReady && fade < 1 && !fadeIn.running) fadeIn.restart()
  }

  Connections {
    target: panel.svc
    function onResetSerialChanged() { fadeIn.stop(); panel.fade = 0; panel.maybeFadeIn() }
    function onFrameChanged() { if (panel.exposed) panel.sync(false) }
  }

  onCurReadyChanged: maybeFadeIn()

  // `omarchy-shell living snapshot <file.png>`: render this screen's picture
  // to a file at full resolution, whether or not windows cover the desktop.
  function snapshot(path, done) {
    sync(true)
    // grabToImage applies the window's pixel ratio itself: logical size in,
    // physical pixels out.
    picture.grabToImage(function(result) { done(result.saveToFile(path)) }, Qt.size(picture.width, picture.height))
  }
  Component.onCompleted: maybeFadeIn()
  onExposedChanged: if (exposed) sync(true)

  // -------------------------------------------------------------------- sync

  property bool hovering: false
  property point cursorUv: Qt.point(0.5, 0.5)
  property real cursorOn: 0

  function lerp(a, b, t) { return a + (b - a) * t }

  function specNum(key, fallback, b) {
    var c = svc.specCur, n = svc.specNext
    var a = c && c[key] !== undefined ? Number(c[key]) : fallback
    return n && n[key] !== undefined ? lerp(a, Number(n[key]), b) : a
  }

  // Image uv (living.json positions) -> screen uv, through the crop.
  function toScreenX(x) { return (x - fx.uvOffset.x) / fx.uvScale.x }
  function toScreenY(y) { return (y - fx.uvOffset.y) / fx.uvScale.y }

  function rgbOf(hex) {
    var h = String(hex || "#FF6B35").replace("#", "")
    return [parseInt(h.substr(0, 2), 16) / 255, parseInt(h.substr(2, 2), 16) / 255, parseInt(h.substr(4, 2), 16) / 255]
  }

  function sync(all) {
    var s = svc
    if (!s || !s.specCur) return
    var b = nextReady ? s.blend : 0
    if (all || s.mainDue) syncMain(s, b)
    if (all || s.atmosDue) syncAtmos(s, b)
    syncWeather(s, b)
  }

  function syncMain(s, b) {
    var k = s.intensity
    fx.blend = b
    fx.time = s.clockTime
    fx.dim = s.dim
    fx.falter = s.falter
    fx.flare = s.flare
    fx.flareColor = s.flareColor
    fx.rec = s.recLevel
    fx.rain = s.rain
    fx.snow = s.snow
    fx.fog = s.fog
    fx.clouds = s.clouds
    fx.storm = s.storm
    fx.wet = s.wet
    fx.snowCover = s.snowCover
    fx.lightning = s.lightning
    fx.weatherGain = s.weatherStrength
    var bl = s.bolt
    fx.bolt = Qt.vector4d(toScreenX(bl[0]), toScreenX(bl[1]), bl[2] < 0 ? -1 : toScreenY(bl[2]), bl[3])
    var g = s.sceneInfo && s.sceneInfo.ground ? s.sceneInfo.ground : [-0.2, 0.7, 0.25]
    fx.ground = Qt.vector4d(g[0], g[1], g[2], 0)
    fx.embers = specNum("embers", 1, b) * k
    fx.daylight = specNum("daylight", 0.5, b)
    fx.sunPower = specNum("sunPower", 0, b)
    var sc = s.specCur.sun || [0.5, 0.15]
    var sn = s.specNext && s.specNext.sun ? s.specNext.sun : sc
    fx.sun = Qt.point(toScreenX(lerp(sc[0], sn[0], b)), toScreenY(lerp(sc[1], sn[1], b)))

    var gc = rgbOf(s.specCur.glowColor)
    var gn = s.specNext ? rgbOf(s.specNext.glowColor) : gc
    fx.glowColor = Qt.rgba(lerp(gc[0], gn[0], b), lerp(gc[1], gn[1], b), lerp(gc[2], gn[2], b), 1)

    var cc = s.specCur.core || [0.5, 0.5]
    var cn = s.specNext && s.specNext.core ? s.specNext.core : cc
    fx.core = Qt.point(toScreenX(lerp(cc[0], cn[0], b)), toScreenY(lerp(cc[1], cn[1], b)))

    cursorOn += ((hovering && s.mouseEnabled ? 1 : 0) - cursorOn) * 0.15

    lightFx.time = s.clockTime
    lightFx.pulse = specNum("pulse", 1, b) * k
    lightFx.breath = specNum("breath", 1, b) * k
    lightFx.twinkle = specNum("twinkle", 1, b) * k
    lightFx.flowPhase = s.flowPhase
    lightFx.inward = s.inward
    lightFx.beat = s.beat
    lightFx.level = s.level
    lightFx.heart = s.heart
    lightFx.rec = s.recLevel
    lightFx.cursorOn = cursorOn
    lightFx.cursor = cursorUv
    lightFx.core = fx.core

    // Events, newest first, in screen uv.
    var now = Date.now()
    var ev = [], st = []
    for (var i = s.events.length - 1; i >= 0 && ev.length < 8; i--) {
      var e = s.events[i]
      if (e.mon !== "*" && e.mon !== screenName) continue
      var age = (now - e.at) / 1000
      if (age > 4.5) continue
      var atCore = e.x < 0
      var ex = atCore ? fx.core.x : (e.img ? toScreenX(e.x) : e.x)
      var ey = atCore ? fx.core.y : (e.img ? toScreenY(e.y) : e.y)
      ev.push(Qt.vector4d(ex, ey, age, e.kind))
      st.push(e.s)
    }
    while (ev.length < 8) { ev.push(Qt.vector4d(0, 0, 0, 0)); st.push(0) }
    lightFx.ev0 = ev[0]; lightFx.ev1 = ev[1]; lightFx.ev2 = ev[2]; lightFx.ev3 = ev[3]
    lightFx.ev4 = ev[4]; lightFx.ev5 = ev[5]; lightFx.ev6 = ev[6]; lightFx.ev7 = ev[7]
    lightFx.evs0 = Qt.vector4d(st[0], st[1], st[2], st[3])
    lightFx.evs1 = Qt.vector4d(st[4], st[5], st[6], st[7])
  }

  function syncAtmos(s, b) {
    var wg = Math.min(1, s.weatherStrength)
    var cover = Math.min(1, Math.max(s.clouds, s.rain * 0.95, s.snow * 0.95, s.storm) * wg)
    var haze = (s.fog * 0.9 + s.rain * 0.28 + s.snow * 0.4 + s.storm * 0.15) * s.weatherStrength
    atmosFx.blend = b
    atmosFx.cover = cover
    atmosFx.raysOn = specNum("sunPower", 0, b) > 0 && haze * 1.2 + cover * 0.2 > 0.02 ? 1 : 0
    atmosFx.drift = Qt.point(s.driftX, s.driftY)
    atmosFx.sun = fx.sun
    atmosFx.ground = fx.ground
  }

  function syncWeather(s, b) {
    if (!s.precipitating) return
    wx.time = s.clockTime
    wx.blend = b
    wx.rain = s.rain
    wx.snow = s.snow
    wx.fog = s.fog
    wx.storm = s.storm
    wx.gust = s.gust
    wx.lightning = s.lightning
    wx.boltDepth = s.boltDepth
    wx.bolt = fx.bolt
    wx.daylight = fx.daylight
    wx.weatherGain = s.weatherStrength
    wx.cursorOn = cursorOn
    wx.cursor = cursorUv
    wx.wind = Qt.point(s.windX, s.windY)
    wx.ground = fx.ground
    wx.glowColor = fx.glowColor
  }

  // ------------------------------------------------------------------ passes

  // Physical pixels of the picture, halved for the soft passes.
  readonly property size pixelSize: Qt.size(Math.max(1, Math.round(picture.width * devicePixelRatio)),
                                            Math.max(1, Math.round(picture.height * devicePixelRatio)))
  readonly property size halfSize: Qt.size(Math.max(1, Math.round(pixelSize.width / 2)),
                                           Math.max(1, Math.round(pixelSize.height / 2)))

  ShaderEffect {
    id: atmosFx
    anchors.fill: parent
    blending: false

    property var scene: sceneMap
    property var lightCur: panel.curLight
    property var lightNext: panel.nextReady ? panel.nextLight : panel.curLight
    property real aspect: fx.aspect
    property real blend: 0
    property real cover: 0
    property real raysOn: 0
    property point uvScale: fx.uvScale
    property point uvOffset: fx.uvOffset
    property point drift: Qt.point(0, 0)
    property point sun: Qt.point(0.5, 0.15)
    property vector4d ground: Qt.vector4d(-0.2, 0.7, 0.25, 0)

    fragmentShader: Qt.resolvedUrl("shaders/atmos.frag.qsb")
  }

  ShaderEffectSource {
    id: atmosTex
    sourceItem: atmosFx
    hideSource: true
    live: true
    textureSize: panel.halfSize
    width: 0; height: 0
  }

  ShaderEffect {
    id: lightFx
    anchors.fill: parent
    blending: false

    property real time: 0
    property real aspect: fx.aspect
    property real pulse: 0
    property real breath: 0
    property real twinkle: 0
    property real flowPhase: 0
    property real inward: 0
    property real beat: 0
    property real level: 0
    property real heart: 0
    property real rec: 0
    property real cursorOn: 0
    property point core: Qt.point(0.5, 0.5)
    property point cursor: Qt.point(0.5, 0.5)
    property vector4d ev0
    property vector4d ev1
    property vector4d ev2
    property vector4d ev3
    property vector4d ev4
    property vector4d ev5
    property vector4d ev6
    property vector4d ev7
    property vector4d evs0
    property vector4d evs1

    fragmentShader: Qt.resolvedUrl("shaders/light.frag.qsb")
  }

  ShaderEffectSource {
    id: lightTexture
    sourceItem: lightFx
    hideSource: true
    live: true
    textureSize: panel.halfSize
    width: 0; height: 0
  }

  // The picture: pass 2, with pass 3 on top.
  Item {
    id: picture
    anchors.fill: parent

    ShaderEffect {
      id: fx
      anchors.fill: parent
      opacity: panel.fade
      visible: opacity > 0
      // While the weather pass redraws faster than this one, keep this one's
      // last frame as a texture instead of re-running it every frame.
      layer.enabled: wx.visible && panel.svc !== null && panel.svc.mainEvery > 1

      readonly property real imageAspect: panel.curEm.implicitHeight > 0
        ? panel.curEm.implicitWidth / panel.curEm.implicitHeight : 1.6
      readonly property real screenAspect: height > 0 ? width / height : 1.6
      readonly property bool wider: screenAspect > imageAspect

      property var emCur: panel.curEm
      property var emNext: panel.nextReady ? panel.nextEm : panel.curEm
      property var wallNext: panel.nextReady ? panel.nextWall : panel.curWall
      property var wallCur: panel.curWall
      property var lightCur: panel.curLight
      property var lightNext: panel.nextReady ? panel.nextLight : panel.curLight
      property var scene: sceneMap
      property var atmos: atmosTex
      property var lightTex: lightTexture

      property real aspect: screenAspect
      // PreserveAspectCrop, centred — the same framing omarchy.background uses.
      property point uvScale: wider ? Qt.point(1, imageAspect / screenAspect) : Qt.point(screenAspect / imageAspect, 1)
      property point uvOffset: Qt.point((1 - uvScale.x) / 2, (1 - uvScale.y) / 2)

      property real time: 0
      property real embers: 0
      property real dim: 1
      property real falter: 0
      property real flare: 0
      property real rec: 0
      property real blend: 0
      property real rain: 0
      property real snow: 0
      property real fog: 0
      property real clouds: 0
      property real storm: 0
      property real wet: 0
      property real snowCover: 0
      property real lightning: 0
      property real daylight: 0.5
      property real sunPower: 0
      property real weatherGain: 1
      property point sun: Qt.point(0.5, 0.15)
      property vector4d bolt: Qt.vector4d(0.5, 0.5, -1, 0)
      property vector4d ground: Qt.vector4d(-0.2, 0.7, 0.25, 0)
      property point core: Qt.point(0.5, 0.5)
      property color glowColor: "#FF6B35"
      property color flareColor: "#FCA311"

      fragmentShader: Qt.resolvedUrl("shaders/living.frag.qsb")
    }

    ShaderEffect {
      id: wx
      anchors.fill: parent
      opacity: panel.fade
      visible: opacity > 0 && panel.svc !== null && panel.svc.precipitating

      property var lightCur: panel.curLight
      property var lightNext: panel.nextReady ? panel.nextLight : panel.curLight
      property var scene: sceneMap
      property var atmos: atmosTex

      property real aspect: fx.aspect
      property point uvScale: fx.uvScale
      property point uvOffset: fx.uvOffset
      property real time: 0
      property real blend: 0
      property real rain: 0
      property real snow: 0
      property real fog: 0
      property real storm: 0
      property real gust: 0
      property real lightning: 0
      property real boltDepth: 0.2
      property real daylight: 0.5
      property real weatherGain: 1
      property real cursorOn: 0
      property point cursor: Qt.point(0.5, 0.5)
      property point wind: Qt.point(0, 0)
      property vector4d ground: Qt.vector4d(-0.2, 0.7, 0.25, 0)
      property vector4d bolt: Qt.vector4d(0.5, 0.5, -1, 0)
      property color glowColor: "#FF6B35"

      fragmentShader: Qt.resolvedUrl("shaders/weather.frag.qsb")
    }
  }

  // ------------------------------------------------------------------- mouse

  MouseArea {
    anchors.fill: parent
    enabled: panel.svc !== null && panel.svc.mouseEnabled
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton | Qt.RightButton
    onContainsMouseChanged: panel.hovering = containsMouse
    onPositionChanged: function(mouse) { panel.cursorUv = Qt.point(mouse.x / width, mouse.y / height) }
    onClicked: function(mouse) {
      if (mouse.button === Qt.LeftButton)
        panel.svc.pushEvent(panel.screenName, 1, mouse.x / width, mouse.y / height, 0.9)
    }
    // Stock omarchy.background behaviour, which this layer now sits over.
    onDoubleClicked: function(mouse) {
      if (mouse.button === Qt.RightButton) panel.svc.openThemeSwitcher()
      else panel.svc.openSelector()
    }
  }
}
