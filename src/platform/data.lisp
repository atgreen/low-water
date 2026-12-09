;;; SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
;;; SPDX-License-Identifier: GPL-3.0-or-later

;;;; Shader programs, materials, themes and the HUD font for the platform.

(in-package #:low-water)

(defparameter +scene-vertex-source+
  "#version 330 core
layout(location=0) in vec3 iCenter; layout(location=1) in vec3 iSize;
layout(location=2) in vec3 iParams; layout(location=3) in float iRoll;
uniform vec3 eye, rightAxis, upAxis, lookAxis; uniform float aspect, focal;
uniform int viewModel, shape; uniform float time; uniform vec4 breaker;
out vec3 vWorld, vNormal, vLocal; flat out vec3 vSize; flat out int vMat;
flat out float vGlow; out float vDepth; out float vFoam;
const int GRID = 96;
void water(vec2 p, float amp, bool breaking, out vec3 d, out vec3 n, out float foam) {
  vec2 dirs[4] = vec2[4](vec2(.958,.287), vec2(-.371,.928), vec2(.8,-.6), vec2(-.981,-.196));
  float lens[4] = float[4](7.0, 4.3, 2.9, 1.7); float amps[4] = float[4](1.0, .55, .35, .2);
  d = vec3(0.0); vec3 g = vec3(0.0); foam = 0.0;
  for (int i = 0; i < 4; ++i) {
    float k = 6.2831853 / lens[i], c = sqrt(9.8 / k), A = amp * amps[i];
    float Q = A > 0.0 ? min(.9, .45 / (k * A * 4.0)) : 0.0;
    float f = k * (dot(dirs[i], p) - c * time), cf = cos(f), sf = sin(f);
    d += vec3(Q*A*dirs[i].x*cf, A*sf, Q*A*dirs[i].y*cf);
    g += vec3(dirs[i].x*k*A*cf, Q*k*A*sf, dirs[i].y*k*A*cf);
  }
  if (amp > 0.0) foam = smoothstep(.55, 1.0, d.y / (amp * 1.9));
  float slope = 0.0;
  if (breaking && breaker.w > .5) {
    float H = breaker.z * (1.0 + .18*sin(.55*p.y + 1.3*time) + .1*sin(1.7*p.y - 2.1*time));
    float u = (p.x - breaker.x) * breaker.y;
    float s = u > 0.0 ? .55 : 2.6;
    float h = H * exp(-(u*u) / (s*s));
    d.y += h;
    d.x += breaker.y * .45 * H * exp(-((u + .35)*(u + .35)) / .45);
    slope = -2.0 * u / (s*s) * h * breaker.y;
    foam = max(foam, smoothstep(.86, .99, h / max(H, .01)) * .8 + smoothstep(.05, .35, u) * smoothstep(.9, .45, u) * .9);
  }
  n = normalize(vec3(-g.x - slope, 1.0 - g.y, -g.z));
}
const vec3 p[8] = vec3[8](vec3(-1,-1,-1),vec3(1,-1,-1),vec3(1,1,-1),vec3(-1,1,-1),vec3(-1,-1,1),vec3(1,-1,1),vec3(1,1,1),vec3(-1,1,1));
const int corners[36] = int[36](0,2,1,0,3,2,4,5,6,4,6,7,0,4,7,0,7,3,1,2,6,1,6,5,0,1,5,0,5,4,3,7,6,3,6,2);
const vec3 normals[6] = vec3[6](vec3(0,0,-1),vec3(0,0,1),vec3(-1,0,0),vec3(1,0,0),vec3(0,-1,0),vec3(0,1,0));
void main() {
  vec3 local, n0;
  if (shape == 1) {
    int tri = gl_VertexID / 3, k = gl_VertexID - tri * 3, quad = tri / 2;
    int ring = quad / 20, seg = quad - ring * 20;
    ivec2 q[4] = ivec2[4](ivec2(ring, seg), ivec2(ring + 1, seg), ivec2(ring + 1, seg + 1), ivec2(ring, seg + 1));
    ivec2 v = (tri - quad * 2) == 0 ? (k == 0 ? q[0] : k == 1 ? q[1] : q[2])
                                    : (k == 0 ? q[0] : k == 1 ? q[2] : q[3]);
    float th = float(v.x) * 3.14159265 / 12.0, ph = float(v.y) * 6.2831853 / 20.0;
    vec3 u = vec3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph));
    local = u * iSize * .5;
    n0 = normalize(u / max(iSize, vec3(1e-4)));
  } else if (shape == 2) {
    int quad = gl_VertexID / 6, k = gl_VertexID - quad * 6;
    ivec2 o[6] = ivec2[6](ivec2(0,0), ivec2(1,0), ivec2(1,1), ivec2(0,0), ivec2(1,1), ivec2(0,1));
    vec2 uv = (vec2(quad - (quad / GRID) * GRID, quad / GRID) + vec2(o[k])) / float(GRID);
    vec2 q = iCenter.xz + (uv - .5) * iSize.xz;
    vec3 d, nn; float foam;
    water(q, iSize.y, iParams.x > .5, d, nn, foam);
    local = vec3(q.x + d.x, iCenter.y + d.y, q.y + d.z) - iCenter;
    n0 = nn; vFoam = foam;
  } else {
    local = p[corners[gl_VertexID]] * iSize * .5;
    n0 = normals[gl_VertexID / 6];
  }
  if (shape != 2) vFoam = 0.0;
  // Roll about the box's own z axis, then yaw about the vertical.
  float cr = cos(iRoll), sr = sin(iRoll);
  vec3 rolled = vec3(cr*local.x - sr*local.y, sr*local.x + cr*local.y, local.z);
  vec3 n1 = vec3(cr*n0.x - sr*n0.y, sr*n0.x + cr*n0.y, n0.z);
  float c = shape == 2 ? 1.0 : cos(iParams.x), s = shape == 2 ? 0.0 : sin(iParams.x);
  vec3 r = vec3(c*rolled.x - s*rolled.z, rolled.y, s*rolled.x + c*rolled.z);
  vec3 n = vec3(c*n1.x - s*n1.z, n1.y, s*n1.x + c*n1.z);
  vec3 world = iCenter + r;
  if (viewModel != 0) {
    world = eye + rightAxis*world.x + upAxis*world.y + lookAxis*world.z;
    n = rightAxis*n.x + upAxis*n.y + lookAxis*n.z;
  }
  vec3 point = world - eye;
  vec3 view = vec3(dot(point,rightAxis), dot(point,upAxis), dot(point,lookAxis));
  float f = viewModel != 0 ? 1.43 : focal;
  const float nearZ = .04, farZ = 160.0;
  gl_Position = vec4(view.x*f/aspect, view.y*f,
      view.z*(farZ+nearZ)/(farZ-nearZ) - 2.0*farZ*nearZ/(farZ-nearZ), view.z);
  vWorld = world; vNormal = n; vLocal = local; vSize = iSize;
  vMat = int(iParams.y + .5); vGlow = iParams.z; vDepth = view.z;
}
")

(defparameter +scene-fragment-source+
  "#version 330 core
in vec3 vWorld, vNormal, vLocal; flat in vec3 vSize; flat in int vMat;
flat in float vGlow; in float vDepth; in float vFoam; out vec4 pixel;
uniform vec3 eye, lookAxis, rightAxisV; uniform float time, flash, fogDensity, waterLevel, tideLevel;
uniform float torch; uniform int viewModel, shape;
uniform vec3 fogColor, ambientSky, ambientGround;
uniform vec4 lightPos[16]; uniform vec3 lightColor[16]; uniform int lightCount;
uniform vec3 albedos[41]; uniform int kinds[41];
float hash(vec2 q) { return fract(sin(dot(q, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 q) { vec2 i = floor(q), f = fract(q); f = f*f*(3.0-2.0*f);
  return mix(mix(hash(i), hash(i+vec2(1,0)), f.x), mix(hash(i+vec2(0,1)), hash(i+vec2(1,1)), f.x), f.y); }
float fbm(vec2 q) { return .5*noise(q) + .25*noise(q*2.03+7.1) + .125*noise(q*4.07+3.3); }
vec3 lin(vec3 c) { return c*c; }
void main() {
  int mat = vMat & 63; bool hostile = vMat >= 64;
  int kind = kinds[mat];
  vec3 base = albedos[mat];
  vec3 N = normalize(vNormal);
  vec3 toEye = eye - vWorld; float dist = length(toEye); vec3 V = toEye / dist;
  if (kind == 7) { pixel = vec4(lin(base) * vGlow, 1.0); return; }
  vec2 uv = abs(N.y) > .5 ? vWorld.xz : (abs(N.x) > .5 ? vec2(vWorld.z, vWorld.y) : vWorld.xy);
  vec3 a = abs(vLocal) * 2.0 / max(vSize, vec3(.001));
  vec3 edgeAxes = abs(N.y) > .5 ? vec3(a.x, a.z, 0) : (abs(N.x) > .5 ? vec3(a.z, a.y, 0) : vec3(a.x, a.y, 0));
  vec2 halfSpan = abs(N.y) > .5 ? vSize.xz*.5 : (abs(N.x) > .5 ? vSize.zy*.5 : vSize.xy*.5);
  float edge = min((1.0-edgeAxes.x)*halfSpan.x, (1.0-edgeAxes.y)*halfSpan.y);
  // Edge wear is sized for the world; the held weapon's parts are a few centimetres.
  if (viewModel != 0) edge *= 6.0;
  float n1 = fbm(uv * 1.7), n2 = noise(uv * 11.0);
  vec3 albedo = lin(base); float gloss = 24.0, specular = .25, alpha = 1.0, wet = 0.0;
  if (kind == 0) {
    vec2 seam = abs(fract(uv / 1.5 + .5) - .5) * 1.5;
    float line = 1.0 - smoothstep(.0, .025, min(seam.x, seam.y));
    albedo *= (.72 + .45*n1) * (.93 + .1*n2) * (1.0 - .45*line);
    wet = smoothstep(.46, .56, fbm(uv*.45 + 3.0));
    albedo *= 1.0 - .45*wet; gloss = mix(18.0, 140.0, wet); specular = mix(.15, 1.4, wet);
  } else if (kind == 1) {
    vec2 cell = uv / vec2(1.5, 1.0);
    vec2 seam = abs(fract(cell) - .5);
    float line = 1.0 - smoothstep(.0, .012, min(.5-seam.x, .5-seam.y)*vec2(1.5,1.0).x);
    float tie = 1.0 - smoothstep(.02, .035, length((fract(cell*vec2(2.0,1.0)) - .5)*vec2(.75,1.0)));
    float streak = noise(vec2(uv.x*7.0, uv.y*.35)) * smoothstep(3.4, .5, vWorld.y);
    albedo *= (.7 + .5*n1) * (.92 + .12*n2) * (1.0 - .35*line) * (1.0 - .5*tie) * (1.0 - .35*streak);
    float tide = tideLevel + .06*sin(uv.x*1.3) + .05*n1;
    float below = 1.0 - smoothstep(tide-.04, tide+.02, vWorld.y);
    albedo = mix(albedo, albedo*vec3(.46,.55,.45), below);
    albedo *= 1.0 - .35*smoothstep(.07,.0,abs(vWorld.y - tide));
    wet = max(below*.6, 1.0 - smoothstep(waterLevel, waterLevel + .25, vWorld.y));
    gloss = mix(14.0, 70.0, wet); specular = mix(.12, .8, wet);
  } else if (kind == 2 || kind == 3) {
    if (kind == 3) {
      float stripe = step(.5, fract((uv.x + uv.y) * 1.25));
      albedo = mix(albedo, vec3(.012), stripe);
    }
    float wear = 1.0 - smoothstep(.0, .025 + .05*n1, edge);
    wear = max(wear, step(.9, noise(uv*38.0)) * step(.55, n1));
    albedo = mix(albedo*(.85+.3*n1), lin(vec3(.52,.53,.55)), wear*.8);
    float grime = smoothstep(.0, -.5, vLocal.y / max(vSize.y, .001)) ;
    albedo *= 1.0 - .4*grime*n1;
    gloss = mix(36.0, 90.0, wear); specular = mix(.35, .9, wear);
    albedo *= 1.0 + .5*(1.0 - smoothstep(.0, .012, edge));
  } else if (kind == 4) {
    float brushed = noise(vec2(uv.x*40.0, uv.y*1.5) + N.xz*9.0);
    albedo *= .8 + .35*brushed; gloss = 80.0; specular = .9;
    albedo *= 1.0 + .8*(1.0 - smoothstep(.0, .008, edge));
  } else if (kind == 5) {
    vec2 g = abs(fract(uv * 7.0) - .5);
    float hole = step(max(g.x, g.y), .36);
    albedo *= mix(1.0, .08, hole) * (.8 + .3*n1); gloss = 60.0; specular = mix(.7, .05, hole);
  } else if (kind == 6) {
    vec2 w = vWorld.xz;
    float t = time;
    vec2 ripple = vec2(sin(w.x*3.1 + t*1.7 + sin(w.y*1.3 + t)), sin(w.y*2.7 - t*1.3 + sin(w.x*1.7)))
      + .6*vec2(noise(w*2.0 + t*.6) - .5, noise(w*2.0 - t*.5 + 9.0) - .5);
    N = normalize(N + vec3(ripple.x*.06, 0.0, ripple.y*.06));
    float fres = .04 + .96*pow(1.0 - max(dot(N, V), 0.0), 5.0);
    albedo = lin(base) * (.8 + .4*noise(w*.8 + t*.15));
    float foam = smoothstep(.58, .78, noise(w*1.7 + vec2(t*.35, -t*.2)) * .6 + noise(w*5.0 - t*.5) * .4);
    albedo += vec3(.10, .13, .13) * foam * step(.5, N.y);
    float crest = clamp(vFoam, 0.0, 1.0) * (.75 + .5*noise(w*3.0 + t*1.5));
    albedo = mix(albedo, vec3(.62, .68, .68), clamp(crest, 0.0, 1.0));
    gloss = 220.0; specular = 2.2; alpha = mix(.72, .96, fres);
    if (vGlow < 0.0) alpha *= -vGlow;
    alpha = max(alpha, .95 * clamp(crest, 0.0, 1.0));
    albedo = mix(albedo, fogColor*.9, fres*.6);
  } else if (kind == 8) {
    float rust = smoothstep(.45, .7, fbm(uv*3.0 + N.xy*4.0));
    albedo = mix(albedo, lin(vec3(.42,.22,.12))*(.7+.5*n2), rust);
    gloss = mix(60.0, 10.0, rust); specular = mix(.8, .1, rust);
  }
  vec3 diffuse0 = vec3(0.0);
  float aoY = abs(N.y) < .5 ? mix(.45, 1.0, smoothstep(.0, .7, vWorld.y)) * mix(1.0, .6, smoothstep(2.6, 3.2, vWorld.y)) : 1.0;
  if (viewModel != 0) aoY = 1.0;
  if (viewModel != 0) diffuse0 = vec3(.16,.18,.21) * (.5 + .5*max(N.y, 0.0)) + vec3(.06,.055,.05) + vec3(.22,.2,.17) * max(dot(N, rightAxisV), 0.0);
  vec3 diffuse = diffuse0 + mix(ambientGround, ambientSky, N.y*.5 + .5) * aoY * (1.0 + 5.0*flash);
  vec3 spec = vec3(0.0);
  for (int i = 0; i < lightCount; ++i) {
    vec3 L = lightPos[i].xyz - vWorld; float d = length(L);
    float att = clamp(1.0 - d / lightPos[i].w, 0.0, 1.0); att *= att;
    if (att <= 0.0) continue;
    L /= d;
    diffuse += lightColor[i] * max(dot(N, L), 0.0) * att;
    spec += lightColor[i] * pow(max(dot(N, normalize(L + V)), 0.0), gloss) * att;
  }
  if (torch > 0.0) {
    vec3 L = V; float cone = smoothstep(.72, .96, dot(-V, lookAxis));
    float att = torch * cone * .5 / (1.0 + .35*dist*dist);
    vec3 tc = vec3(1.0,.93,.80);
    diffuse += tc * max(dot(N, L), 0.0) * att;
    spec += tc * pow(max(dot(N, L), 0.0), gloss) * att * .6;
  }
  if (viewModel != 0) {
    // The held weapon: a warm key from high on the left and a cool rim from behind.
    vec3 K = normalize(vec3(0.0, 1.0, 0.0)*.8 - rightAxisV*.45 - lookAxis*.35);
    diffuse += vec3(.30, .27, .23) * max(dot(N, K), 0.0);
    spec += vec3(.45, .42, .38) * pow(max(dot(N, normalize(K + V)), 0.0), gloss);
    diffuse += vec3(.05, .07, .09) * pow(1.0 - max(dot(N, V), 0.0), 4.0);
  }
  vec3 color = albedo * diffuse + spec * specular * (.2 + .8*max(wet, kind == 6 ? 1.0 : .4));
  // Bevelled edges catch the light on the held weapon.
  if (viewModel != 0) color += albedo * .35 * (1.0 - smoothstep(.0, .009, edge));
  if (vGlow > 0.0 && kind != 7) color += vec3(1.0, .85, .7) * vGlow;
  vec3 outline = vec3(0.0);
  if (hostile) {
    // Live machines: a warm rim on grazing faces and a thin bright line along each part's
    // edges, so the silhouette reads in dark, foggy rooms.
    float rim = shape == 0 ? pow(1.0 - max(dot(N, V), 0.0), 2.5) : .4 * pow(1.0 - max(dot(N, V), 0.0), 4.0);
    float line = shape == 0 ? 1.0 - smoothstep(.0, .012 + dist*.0015, edge) : 0.0;
    outline = vec3(1.0, .36, .18) * (rim*.30 + line*.22);
    color += albedo * (shape == 0 ? .10 : .04) + outline;
  }
  if (viewModel == 0) {
    vec3 dir = -V; vec3 scatter = vec3(0.0);
    for (int i = 0; i < lightCount; ++i) {
      vec3 q = lightPos[i].xyz - eye;
      float t = clamp(dot(q, dir), 0.0, dist);
      float d = length(q - dir*t);
      scatter += lightColor[i] * (.016 * lightPos[i].w) / (1.0 + 18.0*d*d);
    }
    float mist = exp(-max(vWorld.y, 0.0) * 1.6) * .35;
    float fog = 1.0 - exp(-dist * (fogDensity * (1.0 + mist)));
    color = mix(color, fogColor * (1.0 + 4.0*flash), fog) + scatter * min(1.0, dist*.25);
    color += outline * fog * .7;
  }
  pixel = vec4(color, alpha);
}
")

(defparameter +fullscreen-vertex-source+
  "#version 330 core
out vec2 uv;
void main() { vec2 q = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
  uv = q; gl_Position = vec4(q * 2.0 - 1.0, 0.0, 1.0); }
")

(defparameter +bright-fragment-source+
  "#version 330 core
in vec2 uv; out vec4 pixel; uniform sampler2D source; uniform vec2 texel;
void main() {
  vec3 c = texture(source, uv + texel*vec2(-1,-1)).rgb + texture(source, uv + texel*vec2(1,-1)).rgb
         + texture(source, uv + texel*vec2(-1,1)).rgb + texture(source, uv + texel*vec2(1,1)).rgb;
  c *= .25; float l = max(c.r, max(c.g, c.b));
  pixel = vec4(c * smoothstep(.55, 1.6, l), 1.0);
}
")

(defparameter +blur-fragment-source+
  "#version 330 core
in vec2 uv; out vec4 pixel; uniform sampler2D source; uniform vec2 direction;
void main() {
  vec3 c = texture(source, uv).rgb * .227;
  c += (texture(source, uv + direction*1.385).rgb + texture(source, uv - direction*1.385).rgb) * .316;
  c += (texture(source, uv + direction*3.231).rgb + texture(source, uv - direction*3.231).rgb) * .070;
  pixel = vec4(c, 1.0);
}
")

(defparameter +composite-fragment-source+
  "#version 330 core
in vec2 uv; out vec4 pixel;
uniform sampler2D scene, bloom, bloomWide; uniform float time, damage, flash, fade, exposure, desaturate;
float hash(vec2 q) { return fract(sin(dot(q, vec2(12.9898, 78.233))) * 43758.5453); }
vec3 aces(vec3 x) { return clamp((x*(2.51*x + .03)) / (x*(2.43*x + .59) + .14), 0.0, 1.0); }
void main() {
  vec2 c = uv - .5; float r2 = dot(c, c);
  float ca = .002 + damage*.018;
  vec3 col = vec3(texture(scene, uv + c*ca).r, texture(scene, uv).g, texture(scene, uv - c*ca).b);
  col += texture(bloom, uv).rgb * .55 + texture(bloomWide, uv).rgb * .45;
  col *= exposure * (1.0 + flash*.6);
  col = aces(col);
  col = sqrt(col);
  float l = dot(col, vec3(.299, .587, .114));
  col = mix(col, col * vec3(.86, 1.0, 1.1), (1.0 - l) * .55);
  col = mix(col, col * vec3(1.06, 1.0, .9), l * .35);
  col = mix(col, vec3(l), desaturate);
  col *= 1.0 - r2 * 1.05;
  col = mix(col, vec3(.55, .02, .03), damage * smoothstep(.06, .42, r2) * .85);
  col += (hash(uv * vec2(1931.0, 1087.0) + fract(time)) - .5) * .028;
  col *= 1.0 - fade;
  pixel = vec4(col, dot(col, vec3(.299, .587, .114)));
}
")

(defparameter +fxaa-fragment-source+
  "#version 330 core
in vec2 uv; out vec4 pixel; uniform sampler2D source; uniform vec2 texel;
void main() {
  vec3 rgbM = texture(source, uv).rgb;
  float lNW = texture(source, uv + texel*vec2(-1,-1)).a, lNE = texture(source, uv + texel*vec2(1,-1)).a;
  float lSW = texture(source, uv + texel*vec2(-1,1)).a, lSE = texture(source, uv + texel*vec2(1,1)).a;
  float lM = dot(rgbM, vec3(.299,.587,.114));
  float lMin = min(lM, min(min(lNW, lNE), min(lSW, lSE)));
  float lMax = max(lM, max(max(lNW, lNE), max(lSW, lSE)));
  vec2 dir = vec2(-((lNW + lNE) - (lSW + lSE)), (lNW + lSW) - (lNE + lSE));
  float reduce = max((lNW + lNE + lSW + lSE) * .03125, 1.0/128.0);
  float rcp = 1.0 / (min(abs(dir.x), abs(dir.y)) + reduce);
  dir = clamp(dir * rcp, vec2(-8.0), vec2(8.0)) * texel;
  vec3 a = .5 * (texture(source, uv + dir*(1.0/3.0 - .5)).rgb + texture(source, uv + dir*(2.0/3.0 - .5)).rgb);
  vec3 b = a*.5 + .25*(texture(source, uv - dir*.5).rgb + texture(source, uv + dir*.5).rgb);
  float lB = dot(b, vec3(.299,.587,.114));
  pixel = vec4((lB < lMin || lB > lMax) ? a : b, 1.0);
}
")

(defparameter +hud-vertex-source+
  "#version 330 core
layout(location=0) in vec2 position; layout(location=1) in vec4 tint;
uniform vec2 viewport; out vec4 shade;
void main() { shade = tint; gl_Position = vec4(position / viewport * 2.0 - 1.0, 0.0, 1.0); }
")

(defparameter +hud-fragment-source+
  "#version 330 core
in vec4 shade; out vec4 pixel;
void main() { pixel = shade; }
")

;;; Material albedos (r g b) and shading kinds, by material id.
(defparameter +material-albedos+
  (make-array 123 :element-type 'single-float :initial-contents
   '(0.44f0 0.45f0 0.45f0 0.50f0 0.53f0 0.54f0 0.42f0 0.46f0 0.36f0 0.92f0 0.66f0 0.10f0 0.66f0 0.14f0
    0.10f0 0.30f0 1.0f0 0.72f0 0.06f0 0.17f0 0.19f0 1.0f0 0.66f0 0.22f0 0.20f0 0.22f0 0.24f0 0.44f0
    0.54f0 0.56f0 0.58f0 0.46f0 0.38f0 0.42f0 0.52f0 0.47f0 1.0f0 0.42f0 0.10f0 1.0f0 0.10f0 0.06f0
    0.84f0 0.93f0 1.0f0 0.50f0 0.36f0 0.26f0 0.90f0 0.70f0 0.14f0 0.30f0 0.32f0 0.33f0 0.30f0 0.85f0
    1.0f0 1.0f0 0.16f0 0.08f0 1.0f0 0.62f0 0.25f0 0.45f0 0.55f0 0.65f0 0.07f0 0.07f0 0.08f0 0.38f0
    0.40f0 0.42f0 0.74f0 0.75f0 0.72f0 0.16f0 0.32f0 0.52f0 0.25f0 0.27f0 0.28f0 0.30f0 0.30f0 0.30f0
    0.10f0 0.11f0 0.12f0 0.10f0 0.25f0 0.27f0 0.70f0 0.80f0 1.0f0 0.55f0 0.10f0 0.07f0 0.42f0 0.50f0
    0.45f0 0.30f0 0.52f0 0.44f0 0.10f0 0.20f0 0.12f0 0.12f0 0.30f0 0.34f0 0.17f0 0.23f0 0.13f0 0.40f0
    1.0f0 0.85f0 0.38f0 0.40f0 0.42f0 0.27f0 0.29f0 0.35f0 0.44f0 0.24f0 0.62f0)))

(defparameter +material-kinds+
  (make-array 41 :element-type '(signed-byte 32) :initial-contents
   '(0 1 2 3 2 7 6 7 4 1 1 1 7 7 7 8 2 5 7 7 7 7 2 1 2 2 2 4 4 6 7 2 1 8 2 2 2 7 1 2 2)))

;;; Themes: fog (3), sky ambient (3), ground ambient (3), fog density, tide level.
(defparameter +themes+
  #(#(0.016f0 0.026f0 0.034f0 0.087f0 0.109f0 0.131f0 0.043f0 0.043f0 0.046f0 0.055f0 1.05f0)
    #(0.012f0 0.030f0 0.036f0 0.072f0 0.123f0 0.138f0 0.038f0 0.049f0 0.049f0 0.060f0 1.25f0)
    #(0.034f0 0.020f0 0.014f0 0.131f0 0.094f0 0.072f0 0.052f0 0.038f0 0.032f0 0.065f0 1.40f0)
    #(0.016f0 0.034f0 0.026f0 0.080f0 0.131f0 0.104f0 0.041f0 0.052f0 0.043f0 0.055f0 0.90f0)
    #(0.010f0 0.012f0 0.018f0 0.043f0 0.049f0 0.067f0 0.017f0 0.017f0 0.023f0 0.050f0 1.05f0)
    #(0.010f0 0.032f0 0.030f0 0.060f0 0.128f0 0.120f0 0.030f0 0.048f0 0.042f0 0.062f0 1.60f0)
    #(0.030f0 0.036f0 0.046f0 0.150f0 0.165f0 0.190f0 0.050f0 0.052f0 0.058f0 0.040f0 0.70f0)
    #(0.020f0 0.014f0 0.030f0 0.080f0 0.070f0 0.120f0 0.030f0 0.026f0 0.040f0 0.055f0 1.20f0)))

;;; Five-by-seven glyphs, most significant bit at the left edge, top row first.
(defparameter +glyph-chars+ "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,:;!?-/'%+()<>*#\"_=")
(defparameter +glyphs+
  #(#(14 17 17 31 17 17 17)
    #(30 17 17 30 17 17 30)
    #(14 17 16 16 16 17 14)
    #(30 17 17 17 17 17 30)
    #(31 16 16 30 16 16 31)
    #(31 16 16 30 16 16 16)
    #(14 17 16 23 17 17 15)
    #(17 17 17 31 17 17 17)
    #(14 4 4 4 4 4 14)
    #(7 2 2 2 18 18 12)
    #(17 18 20 24 20 18 17)
    #(16 16 16 16 16 16 31)
    #(17 27 21 21 17 17 17)
    #(17 25 21 19 17 17 17)
    #(14 17 17 17 17 17 14)
    #(30 17 17 30 16 16 16)
    #(14 17 17 17 21 18 13)
    #(30 17 17 30 20 18 17)
    #(15 16 16 14 1 1 30)
    #(31 4 4 4 4 4 4)
    #(17 17 17 17 17 17 14)
    #(17 17 17 17 17 10 4)
    #(17 17 17 21 21 27 17)
    #(17 17 10 4 10 17 17)
    #(17 17 10 4 4 4 4)
    #(31 1 2 4 8 16 31)
    #(14 17 19 21 25 17 14)
    #(4 12 4 4 4 4 14)
    #(14 17 1 2 4 8 31)
    #(30 1 1 14 1 1 30)
    #(2 6 10 18 31 2 2)
    #(31 16 16 30 1 1 30)
    #(14 16 16 30 17 17 14)
    #(31 1 2 4 8 8 8)
    #(14 17 17 14 17 17 14)
    #(14 17 17 15 1 1 14)
    #(0 0 0 0 0 12 12)
    #(0 0 0 0 12 4 8)
    #(0 12 12 0 12 12 0)
    #(0 12 12 0 12 4 8)
    #(4 4 4 4 4 0 4)
    #(14 17 1 2 4 0 4)
    #(0 0 0 31 0 0 0)
    #(1 1 2 4 8 16 16)
    #(4 4 8 0 0 0 0)
    #(24 25 2 4 8 19 3)
    #(0 4 4 31 4 4 0)
    #(2 4 8 8 8 4 2)
    #(8 4 2 2 2 4 8)
    #(2 4 8 16 8 4 2)
    #(8 4 2 1 2 4 8)
    #(0 21 14 31 14 21 0)
    #(10 10 31 10 31 10 10)
    #(10 10 0 0 0 0 0)
    #(0 0 0 0 0 0 31)
    #(0 0 31 0 31 0 0)))
