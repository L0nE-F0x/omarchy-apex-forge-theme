.pragma library

// Survey points in the 1672 px painting. The left guide is the centre
// of the railway. Road rows are [height on screen, kerb, median, kerb].
// Use the same camera for all lanes so oncoming traffic shares a horizon.
const railway = [
  [402,523], [371,530], [332,540], [307,548], [283,560],
  [275,570], [273,581], [277,592], [284,601], [295,610],
  [311,620], [330,630], [351,640], [394,660], [440,680],
  [481,700], [514,720], [540,740], [561,760], [581,780],
  [598,800], [614,820], [628,840], [642,860], [655,880],
  [667,900], [679,920], [691,940], [710,975], [732,1020],
  [758,1080], [779,1150], [796,1250], [817,1470], [830,1850]
]
const asphalt = [
  [517,1430,1435,1440], [522,1436,1446,1455], [527,1448,1462,1475],
  [532,1458,1475,1490], [540,1469,1488,1506], [548,1476,1496,1515],
  [555,1478,1499,1519], [562,1477,1497,1519], [570,1471,1492,1515],
  [580,1459,1483,1505], [590,1441,1466,1489], [600,1419,1448,1471],
  [610,1392,1422,1447], [620,1364,1396,1424], [630,1338,1372,1402],
  [640,1313,1349,1382], [650,1291,1331,1366], [660,1273,1313,1353],
  [670,1257,1298,1341], [680,1242,1287,1331], [690,1231,1276,1325],
  [700,1221,1266,1318], [720,1203,1253,1309], [740,1188,1241,1303],
  [760,1174,1235,1299], [780,1163,1230,1299], [800,1154,1228,1302],
  [820,1147,1228,1308], [840,1140,1229,1315], [860,1134,1231,1325],
  [880,1129,1235,1337], [900,1125,1241,1349], [920,1122,1247,1363],
  [940,1120,1254,1382], [965,1117,1264,1405], [1000,1113,1280,1439],
  [1060,1108,1313,1500]
]

// Recover ground coordinates from the painted plane. Distance along a
// guide is measured before projecting, so the bends shorten in perspective.
// The road's distant stretch is faster than the tight foreground curve.
function guide(screenPoints, cx, horizon, focal, elevation, express) {
  const path = []
  for (const p of screenPoints) {
    const scale = (p[1] - horizon) / elevation
    const x = (p[0] - cx) / scale, z = focal / scale
    const prev = path[path.length - 1]
    const pace = express ? scale / (scale + 7) : 1
    const distance = prev ? prev.d + Math.hypot(x-prev.x, z-prev.z) * pace : 0
    path.push({x:x, z:z, d:distance})
  }
  return {points:path, length:path[path.length-1].d, cx:cx, cy:horizon, f:focal, h:elevation}
}

const rail = guide(railway,836,456,795,23,false)
const lanes = []
for (let i = 0; i < 4; i++) {
  const route = []
  for (const p of asphalt) {
    const edge = i < 2 ? p[1] : p[3]
    const u = i === 0 || i === 3 ? 0.74 : 0.26
    route.push([p[2] + (edge-p[2])*u, p[0]])
  }
  lanes.push(guide(route,1220,480,1050,29,true))
}

// Nonuniform Hermite interpolation through each point of the route.
function point(guide, d) {
  const path = guide.points
  let i = 1
  while (i < path.length - 1 && d > path[i].d) i++
  const a = path[Math.max(0, i-2)], b = path[i-1]
  const c = path[i], e = path[Math.min(path.length-1, i+1)]
  const span = c.d - b.d, t = Math.max(0, Math.min(1, (d - b.d) / span))
  const u = 1 - t, blend = t*t*(3 - 2*t)
  const s = span*t*u*u / (c.d - a.d), f = span*t*t*u / (e.d - b.d)
  return {x:b.x + (c.x-b.x)*blend + (c.x-a.x)*s - (e.x-b.x)*f,
          z:b.z + (c.z-b.z)*blend + (c.z-a.z)*s - (e.z-b.z)*f}
}

function face(c, color, points) {
  c.fillStyle = color
  c.beginPath()
  c.moveTo(points[0][0], points[0][1])
  for (let i = 1; i < points.length; i++) c.lineTo(points[i][0], points[i][1])
  c.closePath()
  c.fill()
}

function lamp(c, p, r, hue, halo) {
  const x = p[0], y = p[1]
  const glow = c.createRadialGradient(x, y, 0, x, y, r * 5)
  glow.addColorStop(0, halo)
  glow.addColorStop(1, "rgba(255,120,25,0)")
  c.fillStyle = glow
  c.fillRect(x-r*5, y-r*5, r*10, r*10)
  c.fillStyle = hue
  c.beginPath()
  c.arc(x, y, r, 0, Math.PI*2)
  c.fill()
}

function train(c, distance, phase) {
  const day = phase === "afternoon", dawn = phase === "morning"
  const light = day || dawn
  // The right edge of the tunnel mouth hides each car until it emerges.
  c.save()
  c.beginPath()
  c.moveTo(224,490)
  c.lineTo(379,490)
  c.lineTo(379,552)
  c.lineTo(790,887)
  c.lineTo(790,950)
  for (const p of [[670,950],[646,918],[638,921],[633,905],[615,905],[609,919],[595,902],[558,945],[224,945]])
    c.lineTo(p[0],p[1])
  c.closePath()
  c.clip()

  for (let car = 3; car >= 0; car--) {
    const d = distance - car * 11.85
    if (d < 14 || d > rail.length) continue
    const a = point(rail,d-11.45), b = point(rail,d)
    const end = car ? 1 : 0.85
    const dx = b.x-a.x, dz = b.z-a.z, len = Math.hypot(dx,dz)
    const nx = -dz/len, nz = dx/len
    const side = a.x*nx + a.z*nz < 0 ? 1 : -1
    const width = side*1.46
    function project(t, w, h) {
      const s = 795/(a.z + dz*t + nz*w)
      return [836 + (a.x+dx*t+nx*w)*s, 456+(23-h)*s]
    }
    function body(l,r,low,high,color) {
      face(c,color,[project(l,width,low),project(r,width,low),project(r,width,high),project(l,width,high)])
    }
    function top(l,r,w,h,color) {
      face(c,color,[project(l,-w,h),project(l,w,h),project(r,w,h),project(r,-w,h)])
    }
    function cab(w0,w1,h0,h1,color) {
      face(c,color,[project(end,w0,h0),project(end,w1,h0),project(end,w1,h1),project(end,w0,h1)])
    }

    c.globalAlpha = Math.min(1, (d-14)/25)
    top(-0.02,1.03,2.06,0.04,"rgba(10,9,16,0.55)")
    if (car < 3) top(-0.055,0.01,1.19,2.97,"#121a22")
    body(0,end,0.08,3.31,"#101322")
    body(0,end,0.53,3.19,day ? "#b83322" : dawn ? "#8b281d" : "#541811")
    body(0,end,1.3,2.86,"#141923")
    body(0,end,0.52,0.87,"rgba(22,6,9,0.38)")
    body(0,end,1.02,1.18,light ? "#ffb370" : "#ef6c23")
    body(0,end,2.97,3.15,light ? "#e75526" : "#b5391f")
    for (let k = 0; k < 10; k++) {
      const left = (0.037 + k*0.095)*end
      const edge = k === 0 || k === 9
      const right = left + (edge ? 0.052 : 0.078)*end
      const window = day ? (k%3 ? "#32495d" : "#587185") :
        ((k+car*3)%4 ? "#ffbc5d" : "#ef872b")
      body(left,right,edge ? 1.34 : 1.53,2.67,window)
      body(left,right,2.26,2.64,day ? "#829ab1" : "#ffe5ae")
      if (edge) body(left-0.01,right+0.01,0.58,1.33,"#421a18")
      if ((k*3+car)%5 < 2)
        body(left+0.017,right-0.015,1.53,1.91,"rgba(24,15,23,0.6)")
    }
    top(0,end,1.48,3.31,day ? "#7c828a" : dawn ? "#9d7663" : "#2a3040")
    top(0.02,end-0.02,1.18,3.38,day ? "#b5bdc5" : dawn ? "#dfad8c" : "#434656")
    for (const p of [0.115,car ? 0.60 : 0.50]) {
      top(p,p+0.26,0.88,3.41,light ? "#5e6370" : "#151822")
      top(p,p+0.245,0.75,3.53,light ? "#939499" : "#333744")
      for (let v=0; v<4; v++) top(p+v*0.05,p+v*0.05+0.023,0.59,3.54,"rgba(8,15,21,0.47)")
    }
    top(0.055,end-0.05,0.052,3.55,light ? "#727884" : "#262731")
    body(0,end,3.17,3.28,light ? "#ffe6b5" : "#9294a1")
    body(0,end,0.33,0.51,"#1b1a22")
    for (const pos of [0.075,end-0.1])
      body(pos,pos+0.036,0.08,0.29,"#090b12")
    cab(-1.46,1.46,0.22,3.3,car ? "#141922" : (light ? "#a82b19" : "#61170e"))
    cab(-1.46,1.46,1.28,3.12,"#101621")
    if (car === 0) {
      // Swept observation cab, wraparound glass and recessed headlights.
      function panel(t0,w0,h0,t1,w1,h1,color) {
        face(c,color,[project(t0,-w0,h0),project(t0,w0,h0),project(t1,w1,h1),project(t1,-w1,h1)])
      }
      const red=day ? "#b5311d" : dawn ? "#80251b" : "#591712"
      const a1=project(0.88,0,3.3), b1=project(1.01,0,1.23)
      const screen=c.createLinearGradient(a1[0],a1[1],b1[0],b1[1])
      screen.addColorStop(0,"#090f18")
      screen.addColorStop(0.28,day?"#789fbb":dawn?"#bc8064":"#354359")
      screen.addColorStop(0.75,"#162031")
      screen.addColorStop(1,"#080d13")
      face(c,red,[project(end,width,0.35),project(end,width,3.3),project(0.92,side*1.35,3.1),
        project(1.05,side*1.17,1.25),project(1.04,side*1.19,0.39)])
      face(c,"#101621",[project(end,width,1.3),project(end,width,2.86),
        project(0.93,side*1.31,2.86),project(1.025,side*1.21,1.3)])
      panel(end,1.46,3.31,0.91,1.27,3.22,light?"#bcbcc0":"#383d4c")
      panel(0.91,1.27,3.22,0.95,1.35,2.85,red)
      panel(0.933,1.29,2.97,1.046,1.28,1.26,"#0b0f15")
      panel(0.939,1.17,2.85,1.037,1.15,1.43,screen)
      panel(0.945,0.38,2.91,0.948,0.38,2.78,"#ffb843")
      panel(1.038,1.26,1.35,1.065,1.17,0.54,red)
      panel(1.06,1.18,0.59,1.05,0.97,0.23,"#181923")
      panel(1.06,0.64,0.6,1.05,0.49,0.2,"#060b10")
      panel(1.048,1.23,1.16,1.051,1.22,1.06,"#ff9a38")
      for (const w of [-1,1]) {
        face(c,"#fffad0",[project(1.052,w*1.18,1.13),project(1.052,w*0.57,1.03),
          project(1.057,w*0.77,0.9),project(1.057,w*1.13,0.94)])
        lamp(c,project(1.056,w*0.94,1.03),(day?0.06:0.117)*795/b.z,"#fffeea","#ffb05e")
      }
    }
  }
  c.restore()
}

function railEnd() { return rail.length + 36 }

// Left-hand traffic. Members of one lane keep their headway. The four
// lanes run independently, so vehicles on the inside gradually pass.
const flows = [
  {speed:-6.65, starts:[0.935, 0.679, 0.505, 0.243]},
  {speed:-8.25, starts:[0.869, 0.426, 0.12]},
  {speed: 8.63, starts:[0.74, 0.348, 0.958]},
  {speed: 7.04, starts:[0.625, 0.18, 0.835, 0.436]}
]

// Pearl, copper, titanium, ocean blue, saffron and graphite enamel.
// Each has a sunlit edge, base, side shadow and roof.
const finishes = [
  ["#fffdf1","#dce1e3","#697886","#a7bacd"],
  ["#ffc99b","#e84f18","#7c2213","#f2793b"],
  ["#e4f4fe","#a0b4c1","#455363","#768e9b"],
  ["#77d9ff","#1475a3","#123454","#3d9dc3"],
  ["#fff2bc","#f2a327","#884310","#ffcb5c"],
  ["#a5bbd4","#3a495c","#151c28","#526274"]
]

function traffic(c, seconds, phase) {
  const fleet = []
  for (let i=0; i<4; i++) {
    const flow = flows[i], lane = lanes[i]
    for (let j=0; j<flow.starts.length; j++) {
      const distance = (lane.length + (flow.starts[j]*lane.length + seconds*flow.speed) % lane.length) % lane.length
      const p = point(lane,distance)
      if (p.z > 688 || p.z < 60) continue
      const a = point(lane,distance-0.75), b = point(lane,distance+0.75)
      const len = Math.hypot(b.x-a.x,b.z-a.z)
      fleet.push({p:p, vx:(b.x-a.x)/len, vz:(b.z-a.z)/len, lane:lane,
                  toward:i>1, model:(i+j*2)%3, paint:finishes[(i*2+j*5)%6]})
    }
  }
  c.save()
  c.beginPath()
  c.moveTo(1451,502)
  c.lineTo(1515,502)
  c.lineTo(1517,533)
  c.lineTo(1531,546)
  c.lineTo(1531,960)
  c.lineTo(1079,960)
  c.lineTo(1079,590)
  c.lineTo(1451,546)
  c.closePath()
  c.clip()
  fleet.sort(function(a,b) { return b.p.z - a.p.z })
  for (const car of fleet) vehicle(c,car,phase)
  c.restore()
}

// Project the actual corners of the chassis, glazing, wheels and lamps.
// The longitudinal axis follows the local lane tangent. Positive u is
// always toward the camera. Traffic in the other direction shows its tail.
function vehicle(c,car,phase) {
  const p=car.p, vx=car.vx, vz=car.vz, road=car.lane
  const toward=car.toward, day=phase==="afternoon", lit=!day && phase!=="morning"
  const sport=car.model===0, touring=car.model===1
  const L=sport ? 2.46 : touring ? 2.58 : 2.21
  const W=sport ? 1.03 : touring ? 1.01 : 0.94
  const H=sport ? 1.21 : touring ? 1.58 : 1.39
  const side=(-vz*p.x+vx*p.z < 0) ? 1 : -1
  const scale=road.f/p.z
  function v(u,w,h) {
    const s=road.f/(p.z + vz*u*L + vx*w*W)
    return [road.cx+(p.x + vx*u*L - vz*w*W)*s, road.cy+(road.h-h)*s]
  }
  function quad(color,a,b,d,e) { face(c,color,[a,b,d,e]) }
  function band(u,w,h,r,b,k,color) { quad(color,v(u,-w,h),v(u,w,h),v(r,b,k),v(r,-b,k)) }
  function strip(u,h,k,l,r,color) { quad(color,v(u,l,h),v(u,r,h),v(u,r,k),v(u,l,k)) }
  // Narrow rim light and sky reflections on the glass follow the vehicle.
  function shine(a,b,colors) {
    const g=c.createLinearGradient(a[0],a[1],b[0],b[1])
    for (let n=0; n<colors.length; n++) g.addColorStop(n/(colors.length-1),colors[n])
    return g
  }
  const paint=car.paint
  const light=toward ? "#defbff" : "#ff3920"
  const glass=day ? "#183146" : "#101726"
  const sky=day ? "#79b2d1" : phase==="morning" ? "#d99070" : phase==="evening" ? "#6b5480" : "#34536b"
  const beam=toward ? "rgba(139,231,255,0.24)" : "rgba(255,51,10,0.19)"
  const alpha=Math.max(0, Math.min(1,(scale-1.5)*3))
  c.globalAlpha=alpha
  // Pools of light are in perspective on the road, below the car.
  if (lit && scale > 2.1) {
    const a=v(1,0,0), b=v(toward ? 2.32 : 1.64,0,0)
    const grad=c.createLinearGradient(a[0],a[1],b[0],b[1])
    grad.addColorStop(0,beam)
    grad.addColorStop(1,"rgba(0,0,0,0)")
    band(0.91,0.8,0,toward ? 2.32 : 1.64,1.24,0,grad)
  }
  band(-1.02,1.13,0,1.05,1.13,0,"rgba(8,12,20,0.35)")
  band(-0.91,1,0,0.95,1,0,"rgba(4,6,10,0.78)")
  band(-1,0.9,0.14,1,0.9,0.14,"#090f19")
  const farH=toward ? 0.84 : 0.51, nearH=toward ? (sport?0.47:0.6) : (touring?0.91:0.79)
  const rear=touring ? -0.62 : sport ? -0.33 : -0.48
  const u0=toward ? rear : -0.18, u1=toward ? 0.18 : -rear
  const s=side
  const chassis=[[-1,0.69,farH],[-0.76,1,0.81],[0.73,1,0.76],[1,0.74,nearH]]
  // Shape the wheel arches and shoulders before the glass canopy.
  for (let i=0;i<3;i++) {
    const a=chassis[i],b=chassis[i+1]
    quad(paint[2],v(a[0],s*a[1],0.17),v(b[0],s*b[1],0.17),v(b[0],s*b[1],b[2]),v(a[0],s*a[1],a[2]))
    band(a[0],a[1],a[2],b[0],b[1],b[2],i===1?paint[3]:paint[1])
  }
  quad(paint[1],v(-0.8,s,0.64),v(0.73,s,0.54),v(0.73,s,0.79),v(-0.76,s,0.82))
  if (scale>4) {
    for (const axle of [-0.64,0.64]) {
      const wheel=[]
      for(let n=0;n<12;n++){
        const angle=n*Math.PI/6
        wheel.push(v(axle+0.335*Math.cos(angle)/L,s*1.015,0.342+0.336*Math.sin(angle)))
      }
      face(c,"#090c13",wheel)
      const mid=v(axle,s*1.026,0.34)
      face(c,"#516174",wheel.map(q=>[mid[0]+(q[0]-mid[0])*0.63,mid[1]+(q[1]-mid[1])*0.63]))
    }
    quad(paint[0],v(-0.48,s,0.35),v(0.5,s,0.29),v(0.52,s,0.36),v(-0.49,s,0.4))
  }
  const r0=toward ? -0.81 : -0.65, r1=toward ? 0.65 : 0.81
  band(r0,0.89,0.8,u0,0.7,H,glass)
  quad(glass,v(r0,s*0.9,0.8),v(u0,s*0.7,H),v(u1,s*0.7,H),v(r1,s*0.9,0.8))
  if (scale>4) {
    quad(paint[2],v(0,s*0.94,0.79),v(-0.08,s*0.71,H),v(-0.02,s*0.71,H),v(0.06,s*0.94,0.79))
    quad(paint[0],v(u0,s*0.71,H),v(u1,s*0.71,H),v(u1,s*0.77,H-0.04),v(u0,s*0.77,H-0.04))
  }
  const mid=lit ? "#36506b" : "#567894"
  const enamel=shine(v(1,-0.9,0.6),v(1,0.9,0.6),[paint[2],paint[1],paint[0],paint[1],paint[2]])
  const glare=shine(v(r1,0,0.8),v(u1,0,H),["#08121e",glass,mid,sky,glass])
  // Sloping windscreen, black panoramic roof and a contrasting centre fin.
  band(u0,0.7,H,u1,0.7,H,enamel)
  band(u0+0.02,0.61,H,u1,0.61,H,glass)
  band(u1,0.7,H,r1,0.89,0.78,paint[1])
  face(c,glare,[v(u1,-0.61,H),v(u1,0.61,H),v(r1-0.07,0.82,0.81),v(r1,0.52,0.8),v(r1+0.02,0,0.8),v(r1,-0.52,0.8),v(r1-0.07,-0.82,0.81)])
  if (sport) band(u0,0.09,H,u1,0.09,H,paint[3])
  if (touring) band(u0+0.06,0.72,H,u0+0.14,0.72,H,paint[0])
  // Chamfered bonnet with contrasting outer air intakes and a low splitter.
  band(r1,0.89,0.79,0.98,0.75,nearH,enamel)
  for (const k of [-1,1]) {
    face(c,paint[0],[v(r1,k*0.83,0.79),v(r1,k*0.71,0.80),v(1,k*0.54,nearH)])
    face(c,paint[2],[v(0.73,k,0.76),v(1,k*0.74,nearH),v(0.89,k*0.94,0.65)])
  }
  face(c,"#090f18",[v(0.87,-0.94,0.35),v(0.89,-0.88,0.13),v(1.04,-0.66,0.10),v(1.04,0.66,0.10),v(0.89,0.88,0.13),v(0.87,0.94,0.35)])
  face(c,enamel,[v(0.89,-0.94,0.48),v(1,-0.7,0.21),v(1,0.7,0.21),v(0.89,0.94,0.48),v(0.90,0.93,nearH),v(1.03,0,nearH),v(0.90,-0.93,nearH)])
  quad("#0b111d",v(1,-0.69,0.17),v(1,0.69,0.17),v(1,0.50,nearH*0.59),v(1,-0.50,nearH*0.59))
  if (!day) {
    const tint=lit ? (phase==="night"?"rgba(5,12,32,0.64)":"rgba(20,17,49,0.4)") : "rgba(99,46,21,0.14)"
    band(u0,0.7,H,u1,0.7,H,tint)
    band(r1,0.9,0.8,1,0.80,nearH,tint)
    strip(1,0.15,nearH,-0.77,0.77,tint)
  }
  for (const k of [-1,1]) {
    const bend=toward ? 0.065 : 0.115
    const e=nearH-0.045
    quad("#0b111d",v(1.03,0,e-0.14),v(0.89,k*0.94,e+bend-0.15),v(0.89,k*0.94,e+bend+0.04),v(1.03,0,e+0.04))
    quad(toward?"#9eeafa":"#ff1906",v(1.03,0,e-0.055),v(0.9,k*0.91,e+bend-0.055),v(0.9,k*0.91,e+bend),v(1.03,0,e))
    quad(light,v(1,k*0.43,e-0.07),v(0.9,k*0.90,e+bend-0.09),v(0.9,k*0.90,e+bend),v(1,k*0.43,e))
    if (scale>5) {
      strip(1,0.24,0.36,k*0.74,k*0.81,light)
      if (!toward) strip(1,0.31,0.36,k*0.22,k*0.56,"#ff4624")
    }
    if (lit) lamp(c,v(0.95,k*0.69,e),Math.max(0.38,0.075*scale),light,toward ? "#9cecff" : "#ff180b")
  }
  c.globalAlpha=1
}

