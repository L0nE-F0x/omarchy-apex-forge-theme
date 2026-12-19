pragma ComponentBehavior: Bound
import QtQuick
import "Transit.js" as Transit

// Transparent movement over the still. Match Omarchy's PreserveAspectCrop.
Item {
  id: root
  required property string phase
  required property url wallpaper
  property bool playing: false
  property int fps: 24
  property real seconds: 0
  readonly property real distance: ((seconds + 23) % 83) * 8.5

  Timer {
    interval: Math.round(1000 / root.fps)
    running: root.playing
    repeat: true
    property double last: 0
    onRunningChanged: last = 0
    onTriggered: {
      const now = Date.now()
      if (last > 0) root.seconds += Math.max(0, Math.min(now - last, 100)) / 1000
      last = now
    }
  }

  // Use the actual luminous bands as an emission mask. Only this crop is
  // uploaded, once per wallpaper. Work in the final 2560 x 1440 artwork's
  // coordinates, independently of the original transit guides below.
  Image {
    id: disk
    source: root.wallpaper
    sourceClipRect: Qt.rect(1016, 264, 840, 344)
    visible: false
    asynchronous: true
  }
  ShaderEffect {
    id: ring
    readonly property real cropScale: Math.max(root.width / 2560, root.height / 1440)
    x: root.width / 2 + (disk.sourceClipRect.x - 1280) * cropScale
    y: root.height / 2 + (disk.sourceClipRect.y - 720) * cropScale
    width: disk.sourceClipRect.width * cropScale
    height: disk.sourceClipRect.height * cropScale
    visible: disk.status === Image.Ready
    property Image emission: disk
    // Measured center in the crop, photon ring radius, exposure.
    property vector4d horizon: root.phase === "afternoon" ? Qt.vector4d(421.7, 202.9, 132.4, 1.05)
                             : root.phase === "evening" ? Qt.vector4d(421.2, 201.9, 132.1, 0.90)
                             : root.phase === "night" ? Qt.vector4d(421.1, 201.9, 132.3, 0.78)
                             : Qt.vector4d(421.2, 201.7, 132.3, 1.0)
    property real orbit: (root.seconds % 120) * (2 * Math.PI / 120)
    fragmentShader: Qt.resolvedUrl("shaders/singularity.frag.qsb")

    // A narrow strip follows each orbit. Integer revolutions in two
    // minutes keep the whole disk continuous when the clock wraps.
    Repeater {
      model: 9
      ShaderEffect {
        required property int index
        anchors.fill: parent
        property real turns: index + 3
        property real orbit: ring.orbit
        property real pixelScale: ring.cropScale
        property vector4d horizon: ring.horizon
        property Image emission: disk
        mesh: GridMesh { resolution: Qt.size(512, 1) }
        vertexShader: Qt.resolvedUrl("shaders/disk.vert.qsb")
        fragmentShader: Qt.resolvedUrl("shaders/disk.frag.qsb")
      }
    }
  }

  Item {
    anchors.centerIn: parent
    width: 1672
    height: 940.5
    scale: Math.max(root.width / width, root.height / height)

    component Detail: Canvas {
      property real time
      property string phase: root.phase
      transformOrigin: Item.TopLeft
      scale: 0.625
      antialiasing: true
      onTimeChanged: if (visible) requestPaint()
      onPhaseChanged: if (visible) requestPaint()
      onVisibleChanged: if (visible) requestPaint()
      function begin() {
        const c = getContext("2d")
        c.reset()
        c.clearRect(0, 0, width, height)
        c.scale(1/scale, 1/scale)
        c.translate(-x,-y)
        return c
      }
    }
    Detail {
      x: 228; y: 490
      width: 864; height: 728
      time: root.distance
      visible: time > 13 && time < Transit.railEnd()
      onPaint: Transit.train(begin(),time,phase)
    }
    Detail {
      x: 1080; y: 495
      width: 740; height: 720
      time: root.seconds
      onPaint: Transit.traffic(begin(),time,phase)
    }
    // The sign at the left is dark by day. Pick out its existing louvers.
    Detail {
      x: 44; y: 184
      width: 42; height: 190
      visible: phase === "evening" || phase === "night"
      time: root.seconds
      onPaint: {
        const c = begin()
        c.translate(48,195)
        c.transform(1,0.32,0,1,0,0)
        for (let i = 0; i < 16; ++i) {
          const d = (time % 11) * 2.1 - i - 3
          c.fillStyle = "rgba(255,235,150," + (0.52 * Math.exp(-d*d*0.49)) + ")"
          c.fillRect(0, i*6, 15, 1.25)
        }
      }
    }
  }
}
