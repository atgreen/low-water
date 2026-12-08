// SPDX-FileCopyrightText: 2026 Anthony Green <green@moxielogic.com>
// SPDX-License-Identifier: GPL-3.0-or-later

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#else
#define GL_GLEXT_PROTOTYPES
#endif
#include <SDL3/SDL.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <math.h>
#include <stdio.h>
#include <stddef.h>
#include <string.h>

/* Low Water native layer: SDL3 window, input and audio, and a small OpenGL 3.3
   renderer for lit, procedurally textured boxes with an HDR post-process chain.
   Lisp submits boxes, lights and HUD primitives every frame. */

#ifdef _WIN32
/* opengl32.dll exports only OpenGL 1.1. Everything newer comes from the driver
   once a context exists; these pointers keep the standard names. */
#define LW_GL_FUNCTIONS(X) \
    X(PFNGLACTIVETEXTUREPROC, glActiveTexture) \
    X(PFNGLATTACHSHADERPROC, glAttachShader) \
    X(PFNGLBINDBUFFERPROC, glBindBuffer) \
    X(PFNGLBINDFRAMEBUFFERPROC, glBindFramebuffer) \
    X(PFNGLBINDRENDERBUFFERPROC, glBindRenderbuffer) \
    X(PFNGLBINDVERTEXARRAYPROC, glBindVertexArray) \
    X(PFNGLBUFFERDATAPROC, glBufferData) \
    X(PFNGLCHECKFRAMEBUFFERSTATUSPROC, glCheckFramebufferStatus) \
    X(PFNGLCOMPILESHADERPROC, glCompileShader) \
    X(PFNGLCREATEPROGRAMPROC, glCreateProgram) \
    X(PFNGLCREATESHADERPROC, glCreateShader) \
    X(PFNGLDELETEBUFFERSPROC, glDeleteBuffers) \
    X(PFNGLDELETEFRAMEBUFFERSPROC, glDeleteFramebuffers) \
    X(PFNGLDELETEPROGRAMPROC, glDeleteProgram) \
    X(PFNGLDELETERENDERBUFFERSPROC, glDeleteRenderbuffers) \
    X(PFNGLDELETESHADERPROC, glDeleteShader) \
    X(PFNGLDELETEVERTEXARRAYSPROC, glDeleteVertexArrays) \
    X(PFNGLDRAWARRAYSINSTANCEDPROC, glDrawArraysInstanced) \
    X(PFNGLENABLEVERTEXATTRIBARRAYPROC, glEnableVertexAttribArray) \
    X(PFNGLFRAMEBUFFERRENDERBUFFERPROC, glFramebufferRenderbuffer) \
    X(PFNGLFRAMEBUFFERTEXTURE2DPROC, glFramebufferTexture2D) \
    X(PFNGLGENBUFFERSPROC, glGenBuffers) \
    X(PFNGLGENFRAMEBUFFERSPROC, glGenFramebuffers) \
    X(PFNGLGENRENDERBUFFERSPROC, glGenRenderbuffers) \
    X(PFNGLGENVERTEXARRAYSPROC, glGenVertexArrays) \
    X(PFNGLGETPROGRAMINFOLOGPROC, glGetProgramInfoLog) \
    X(PFNGLGETPROGRAMIVPROC, glGetProgramiv) \
    X(PFNGLGETSHADERINFOLOGPROC, glGetShaderInfoLog) \
    X(PFNGLGETSHADERIVPROC, glGetShaderiv) \
    X(PFNGLGETUNIFORMLOCATIONPROC, glGetUniformLocation) \
    X(PFNGLLINKPROGRAMPROC, glLinkProgram) \
    X(PFNGLRENDERBUFFERSTORAGEPROC, glRenderbufferStorage) \
    X(PFNGLSHADERSOURCEPROC, glShaderSource) \
    X(PFNGLUNIFORM1FPROC, glUniform1f) \
    X(PFNGLUNIFORM1IPROC, glUniform1i) \
    X(PFNGLUNIFORM1IVPROC, glUniform1iv) \
    X(PFNGLUNIFORM2FPROC, glUniform2f) \
    X(PFNGLUNIFORM3FVPROC, glUniform3fv) \
    X(PFNGLUNIFORM4FVPROC, glUniform4fv) \
    X(PFNGLUSEPROGRAMPROC, glUseProgram) \
    X(PFNGLVERTEXATTRIBDIVISORPROC, glVertexAttribDivisor) \
    X(PFNGLVERTEXATTRIBPOINTERPROC, glVertexAttribPointer)
#define LW_GL_DECLARE(type, name) static type name;
LW_GL_FUNCTIONS(LW_GL_DECLARE)

static bool load_gl_functions(void) {
#define LW_GL_LOAD(type, name) \
    if (!(name = (type) SDL_GL_GetProcAddress(#name))) { \
        SDL_SetError("OpenGL function %s is unavailable", #name); \
        return false; \
    }
    LW_GL_FUNCTIONS(LW_GL_LOAD)
    return true;
}
#else
static bool load_gl_functions(void) { return true; }
#endif

static SDL_Window *window;
static SDL_GLContext context;
static SDL_AudioStream *audio;
static int width, height, smoke_mode;
static float mouse_x, mouse_y;
static unsigned int window_events;

/* ------------------------------------------------------------------ shaders */

static const char *scene_vertex_source =
    "#version 330 core\n"
    "layout(location=0) in vec3 iCenter; layout(location=1) in vec3 iSize;\n"
    "layout(location=2) in vec3 iParams;\n"
    "uniform vec3 eye, rightAxis, upAxis, lookAxis; uniform float aspect, focal;\n"
    "uniform int viewModel, shape; uniform float time; uniform vec4 breaker;\n"
    "out vec3 vWorld, vNormal, vLocal; flat out vec3 vSize; flat out int vMat;\n"
    "flat out float vGlow; out float vDepth; out float vFoam;\n"
    /* Water surfaces: a grid displaced by four summed Gerstner waves (swell AMP),
       optionally carrying a breaking wave across x (BREAKER: front, dir, height, on). */
    "const int GRID = 96;\n"
    "void water(vec2 p, float amp, bool breaking, out vec3 d, out vec3 n, out float foam) {\n"
    "  vec2 dirs[4] = vec2[4](vec2(.958,.287), vec2(-.371,.928), vec2(.8,-.6), vec2(-.981,-.196));\n"
    "  float lens[4] = float[4](7.0, 4.3, 2.9, 1.7); float amps[4] = float[4](1.0, .55, .35, .2);\n"
    "  d = vec3(0.0); vec3 g = vec3(0.0); foam = 0.0;\n"
    "  for (int i = 0; i < 4; ++i) {\n"
    "    float k = 6.2831853 / lens[i], c = sqrt(9.8 / k), A = amp * amps[i];\n"
    "    float Q = A > 0.0 ? min(.9, .45 / (k * A * 4.0)) : 0.0;\n"
    "    float f = k * (dot(dirs[i], p) - c * time), cf = cos(f), sf = sin(f);\n"
    "    d += vec3(Q*A*dirs[i].x*cf, A*sf, Q*A*dirs[i].y*cf);\n"
    "    g += vec3(dirs[i].x*k*A*cf, Q*k*A*sf, dirs[i].y*k*A*cf);\n"
    "  }\n"
    "  if (amp > 0.0) foam = smoothstep(.55, 1.0, d.y / (amp * 1.9));\n"
    "  float slope = 0.0;\n"
    "  if (breaking && breaker.w > .5) {\n"
    "    float H = breaker.z * (1.0 + .18*sin(.55*p.y + 1.3*time) + .1*sin(1.7*p.y - 2.1*time));\n"
    "    float u = (p.x - breaker.x) * breaker.y;\n" /* distance ahead of the crest */
    "    float s = u > 0.0 ? .55 : 2.6;\n" /* steep face ahead, long back slope behind */
    "    float h = H * exp(-(u*u) / (s*s));\n"
    "    d.y += h;\n"
    "    d.x += breaker.y * .45 * H * exp(-((u + .35)*(u + .35)) / .45);\n" /* the crest leans over its face */
    "    slope = -2.0 * u / (s*s) * h * breaker.y;\n"
    "    foam = max(foam, smoothstep(.86, .99, h / max(H, .01)) * .8 + smoothstep(.05, .35, u) * smoothstep(.9, .45, u) * .9);\n"
    "  }\n"
    "  n = normalize(vec3(-g.x - slope, 1.0 - g.y, -g.z));\n"
    "}\n"
    "const vec3 p[8] = vec3[8](vec3(-1,-1,-1),vec3(1,-1,-1),vec3(1,1,-1),vec3(-1,1,-1),"
    "vec3(-1,-1,1),vec3(1,-1,1),vec3(1,1,1),vec3(-1,1,1));\n"
    "const int corners[36] = int[36](0,2,1,0,3,2,4,5,6,4,6,7,0,4,7,0,7,3,1,2,6,1,6,5,"
    "0,1,5,0,5,4,3,7,6,3,6,2);\n"
    "const vec3 normals[6] = vec3[6](vec3(0,0,-1),vec3(0,0,1),vec3(-1,0,0),vec3(1,0,0),"
    "vec3(0,-1,0),vec3(0,1,0));\n"
    "void main() {\n"
    "  vec3 local, n0;\n"
    "  if (shape == 1) {\n" /* ellipsoid: 20 x 12 latitude-longitude quads, two triangles each */
    "    int tri = gl_VertexID / 3, k = gl_VertexID - tri * 3, quad = tri / 2;\n"
    "    int ring = quad / 20, seg = quad - ring * 20;\n"
    "    ivec2 q[4] = ivec2[4](ivec2(ring, seg), ivec2(ring + 1, seg), ivec2(ring + 1, seg + 1), ivec2(ring, seg + 1));\n"
    "    ivec2 v = (tri - quad * 2) == 0 ? (k == 0 ? q[0] : k == 1 ? q[1] : q[2])\n"
    "                                    : (k == 0 ? q[0] : k == 1 ? q[2] : q[3]);\n"
    "    float th = float(v.x) * 3.14159265 / 12.0, ph = float(v.y) * 6.2831853 / 20.0;\n"
    "    vec3 u = vec3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph));\n"
    "    local = u * iSize * .5;\n"
    "    n0 = normalize(u / max(iSize, vec3(1e-4)));\n"
    "  } else if (shape == 2) {\n"
    "    int quad = gl_VertexID / 6, k = gl_VertexID - quad * 6;\n"
    "    ivec2 o[6] = ivec2[6](ivec2(0,0), ivec2(1,0), ivec2(1,1), ivec2(0,0), ivec2(1,1), ivec2(0,1));\n"
    "    vec2 uv = (vec2(quad - (quad / GRID) * GRID, quad / GRID) + vec2(o[k])) / float(GRID);\n"
    "    vec2 q = iCenter.xz + (uv - .5) * iSize.xz;\n"
    "    vec3 d, nn; float foam;\n"
    "    water(q, iSize.y, iParams.x > .5, d, nn, foam);\n"
    "    local = vec3(q.x + d.x, iCenter.y + d.y, q.y + d.z) - iCenter;\n"
    "    n0 = nn; vFoam = foam;\n"
    "  } else {\n"
    "    local = p[corners[gl_VertexID]] * iSize * .5;\n"
    "    n0 = normals[gl_VertexID / 6];\n"
    "  }\n"
    "  if (shape != 2) vFoam = 0.0;\n"
    "  float c = shape == 2 ? 1.0 : cos(iParams.x), s = shape == 2 ? 0.0 : sin(iParams.x);\n"
    "  vec3 r = vec3(c*local.x - s*local.z, local.y, s*local.x + c*local.z);\n"
    "  vec3 n = vec3(c*n0.x - s*n0.z, n0.y, s*n0.x + c*n0.z);\n"
    "  vec3 world = iCenter + r;\n"
    "  if (viewModel != 0) {\n"
    "    world = eye + rightAxis*world.x + upAxis*world.y + lookAxis*world.z;\n"
    "    n = rightAxis*n.x + upAxis*n.y + lookAxis*n.z;\n"
    "  }\n"
    "  vec3 point = world - eye;\n"
    "  vec3 view = vec3(dot(point,rightAxis), dot(point,upAxis), dot(point,lookAxis));\n"
    "  float f = viewModel != 0 ? 1.43 : focal;\n"
    "  const float nearZ = .04, farZ = 160.0;\n"
    "  gl_Position = vec4(view.x*f/aspect, view.y*f,\n"
    "      view.z*(farZ+nearZ)/(farZ-nearZ) - 2.0*farZ*nearZ/(farZ-nearZ), view.z);\n"
    "  vWorld = world; vNormal = n; vLocal = local; vSize = iSize;\n"
    "  vMat = int(iParams.y + .5); vGlow = iParams.z; vDepth = view.z;\n"
    "}\n";

static const char *scene_fragment_source =
    "#version 330 core\n"
    "in vec3 vWorld, vNormal, vLocal; flat in vec3 vSize; flat in int vMat;\n"
    "flat in float vGlow; in float vDepth; in float vFoam; out vec4 pixel;\n"
    "uniform vec3 eye, lookAxis, rightAxisV; uniform float time, flash, fogDensity, waterLevel, tideLevel;\n"
    "uniform float torch; uniform int viewModel;\n"
    "uniform vec3 fogColor, ambientSky, ambientGround;\n"
    "uniform vec4 lightPos[16]; uniform vec3 lightColor[16]; uniform int lightCount;\n"
    "uniform vec3 albedos[40]; uniform int kinds[40];\n"
    "float hash(vec2 q) { return fract(sin(dot(q, vec2(127.1, 311.7))) * 43758.5453); }\n"
    "float noise(vec2 q) { vec2 i = floor(q), f = fract(q); f = f*f*(3.0-2.0*f);\n"
    "  return mix(mix(hash(i), hash(i+vec2(1,0)), f.x), mix(hash(i+vec2(0,1)), hash(i+vec2(1,1)), f.x), f.y); }\n"
    "float fbm(vec2 q) { return .5*noise(q) + .25*noise(q*2.03+7.1) + .125*noise(q*4.07+3.3); }\n"
    "vec3 lin(vec3 c) { return c*c; }\n"
    "void main() {\n"
    "  int kind = kinds[vMat];\n"
    "  vec3 base = albedos[vMat];\n"
    "  vec3 N = normalize(vNormal);\n"
    "  vec3 toEye = eye - vWorld; float dist = length(toEye); vec3 V = toEye / dist;\n"
    "  if (kind == 7) { pixel = vec4(lin(base) * vGlow, 1.0); return; }\n"
    "  vec2 uv = abs(N.y) > .5 ? vWorld.xz : (abs(N.x) > .5 ? vec2(vWorld.z, vWorld.y) : vWorld.xy);\n"
    "  vec3 a = abs(vLocal) * 2.0 / max(vSize, vec3(.001));\n"
    "  vec3 edgeAxes = abs(N.y) > .5 ? vec3(a.x, a.z, 0) : (abs(N.x) > .5 ? vec3(a.z, a.y, 0) : vec3(a.x, a.y, 0));\n"
    "  vec2 halfSpan = abs(N.y) > .5 ? vSize.xz*.5 : (abs(N.x) > .5 ? vSize.zy*.5 : vSize.xy*.5);\n"
    "  float edge = min((1.0-edgeAxes.x)*halfSpan.x, (1.0-edgeAxes.y)*halfSpan.y);\n"
    "  float n1 = fbm(uv * 1.7), n2 = noise(uv * 11.0);\n"
    "  vec3 albedo = lin(base); float gloss = 24.0, specular = .25, alpha = 1.0, wet = 0.0;\n"
    "  if (kind == 0) {\n" /* poured floor with puddles */
    "    vec2 seam = abs(fract(uv / 1.5 + .5) - .5) * 1.5;\n"
    "    float line = 1.0 - smoothstep(.0, .025, min(seam.x, seam.y));\n"
    "    albedo *= (.72 + .45*n1) * (.93 + .1*n2) * (1.0 - .45*line);\n"
    "    wet = smoothstep(.46, .56, fbm(uv*.45 + 3.0));\n"
    "    albedo *= 1.0 - .45*wet; gloss = mix(18.0, 140.0, wet); specular = mix(.15, 1.4, wet);\n"
    "  } else if (kind == 1) {\n" /* board-formed concrete with tide marks */
    "    vec2 cell = uv / vec2(1.5, 1.0);\n"
    "    vec2 seam = abs(fract(cell) - .5);\n"
    "    float line = 1.0 - smoothstep(.0, .012, min(.5-seam.x, .5-seam.y)*vec2(1.5,1.0).x);\n"
    "    float tie = 1.0 - smoothstep(.02, .035, length((fract(cell*vec2(2.0,1.0)) - .5)*vec2(.75,1.0)));\n"
    "    float streak = noise(vec2(uv.x*7.0, uv.y*.35)) * smoothstep(3.4, .5, vWorld.y);\n"
    "    albedo *= (.7 + .5*n1) * (.92 + .12*n2) * (1.0 - .35*line) * (1.0 - .5*tie) * (1.0 - .35*streak);\n"
    "    float tide = tideLevel + .06*sin(uv.x*1.3) + .05*n1;\n"
    "    float below = 1.0 - smoothstep(tide-.04, tide+.02, vWorld.y);\n"
    "    albedo = mix(albedo, albedo*vec3(.46,.55,.45), below);\n"
    "    albedo *= 1.0 - .35*smoothstep(.07,.0,abs(vWorld.y - tide));\n"
    "    wet = max(below*.6, 1.0 - smoothstep(waterLevel, waterLevel + .25, vWorld.y));\n"
    "    gloss = mix(14.0, 70.0, wet); specular = mix(.12, .8, wet);\n"
    "  } else if (kind == 2 || kind == 3) {\n" /* painted steel, hazard stripes */
    "    if (kind == 3) {\n"
    "      float stripe = step(.5, fract((uv.x + uv.y) * 1.25));\n"
    "      albedo = mix(albedo, vec3(.012), stripe);\n"
    "    }\n"
    "    float wear = 1.0 - smoothstep(.0, .025 + .05*n1, edge);\n"
    "    wear = max(wear, step(.9, noise(uv*38.0)) * step(.55, n1));\n"
    "    albedo = mix(albedo*(.85+.3*n1), lin(vec3(.52,.53,.55)), wear*.8);\n"
    "    float grime = smoothstep(.0, -.5, vLocal.y / max(vSize.y, .001)) ;\n"
    "    albedo *= 1.0 - .4*grime*n1;\n"
    "    gloss = mix(36.0, 90.0, wear); specular = mix(.35, .9, wear);\n"
    "    albedo *= 1.0 + .5*(1.0 - smoothstep(.0, .012, edge));\n"
    "  } else if (kind == 4) {\n" /* dark machined steel */
    "    float brushed = noise(vec2(uv.x*40.0, uv.y*1.5) + N.xz*9.0);\n"
    "    albedo *= .8 + .35*brushed; gloss = 80.0; specular = .9;\n"
    "    albedo *= 1.0 + .8*(1.0 - smoothstep(.0, .008, edge));\n"
    "  } else if (kind == 5) {\n" /* grate */
    "    vec2 g = abs(fract(uv * 7.0) - .5);\n"
    "    float hole = step(max(g.x, g.y), .36);\n"
    "    albedo *= mix(1.0, .08, hole) * (.8 + .3*n1); gloss = 60.0; specular = mix(.7, .05, hole);\n"
    "  } else if (kind == 6) {\n" /* water */
    "    vec2 w = vWorld.xz;\n"
    "    float t = time;\n"
    "    vec2 ripple = vec2(sin(w.x*3.1 + t*1.7 + sin(w.y*1.3 + t)), sin(w.y*2.7 - t*1.3 + sin(w.x*1.7)))\n"
    "      + .6*vec2(noise(w*2.0 + t*.6) - .5, noise(w*2.0 - t*.5 + 9.0) - .5);\n"
    "    N = normalize(N + vec3(ripple.x*.06, 0.0, ripple.y*.06));\n" /* ripple the real surface */
    "    float fres = .04 + .96*pow(1.0 - max(dot(N, V), 0.0), 5.0);\n"
    "    albedo = lin(base) * (.8 + .4*noise(w*.8 + t*.15));\n"
    "    float foam = smoothstep(.58, .78, noise(w*1.7 + vec2(t*.35, -t*.2)) * .6 + noise(w*5.0 - t*.5) * .4);\n"
    "    albedo += vec3(.10, .13, .13) * foam * step(.5, N.y);\n"
    "    float crest = clamp(vFoam, 0.0, 1.0) * (.75 + .5*noise(w*3.0 + t*1.5));\n"
    "    albedo = mix(albedo, vec3(.62, .68, .68), clamp(crest, 0.0, 1.0));\n"
    "    gloss = 220.0; specular = 2.2; alpha = mix(.72, .96, fres);\n"
    "    if (vGlow < 0.0) alpha *= -vGlow;\n"
    "    alpha = max(alpha, .95 * clamp(crest, 0.0, 1.0));\n" /* negative glow: opacity of a thin sheet */
    "    albedo = mix(albedo, fogColor*.9, fres*.6);\n"
    "  } else if (kind == 8) {\n" /* corroded pipe */
    "    float rust = smoothstep(.45, .7, fbm(uv*3.0 + N.xy*4.0));\n"
    "    albedo = mix(albedo, lin(vec3(.42,.22,.12))*(.7+.5*n2), rust);\n"
    "    gloss = mix(60.0, 10.0, rust); specular = mix(.8, .1, rust);\n"
    "  }\n"
    "  vec3 diffuse0 = vec3(0.0);\n"
    "  float aoY = abs(N.y) < .5 ? mix(.45, 1.0, smoothstep(.0, .7, vWorld.y)) * mix(1.0, .6, smoothstep(2.6, 3.2, vWorld.y)) : 1.0;\n"
    "  if (viewModel != 0) aoY = 1.0;\n"
    "  if (viewModel != 0) diffuse0 = vec3(.16,.18,.21) * (.5 + .5*max(N.y, 0.0)) + vec3(.06,.055,.05) + vec3(.22,.2,.17) * max(dot(N, rightAxisV), 0.0);\n"
    "  vec3 diffuse = diffuse0 + mix(ambientGround, ambientSky, N.y*.5 + .5) * aoY * (1.0 + 5.0*flash);\n"
    "  vec3 spec = vec3(0.0);\n"
    "  for (int i = 0; i < lightCount; ++i) {\n"
    "    vec3 L = lightPos[i].xyz - vWorld; float d = length(L);\n"
    "    float att = clamp(1.0 - d / lightPos[i].w, 0.0, 1.0); att *= att;\n"
    "    if (att <= 0.0) continue;\n"
    "    L /= d;\n"
    "    diffuse += lightColor[i] * max(dot(N, L), 0.0) * att;\n"
    "    spec += lightColor[i] * pow(max(dot(N, normalize(L + V)), 0.0), gloss) * att;\n"
    "  }\n"
    "  if (torch > 0.0) {\n"
    "    vec3 L = V; float cone = smoothstep(.72, .96, dot(-V, lookAxis));\n"
    "    float att = torch * cone * .5 / (1.0 + .35*dist*dist);\n"
    "    vec3 tc = vec3(1.0,.93,.80);\n"
    "    diffuse += tc * max(dot(N, L), 0.0) * att;\n"
    "    spec += tc * pow(max(dot(N, L), 0.0), gloss) * att * .6;\n"
    "  }\n"
    "  vec3 color = albedo * diffuse + spec * specular * (.2 + .8*max(wet, kind == 6 ? 1.0 : .4));\n"
    "  if (vGlow > 0.0 && kind != 7) color += vec3(1.0, .85, .7) * vGlow;\n"
    "  if (viewModel == 0) {\n"
    "    vec3 dir = -V; vec3 scatter = vec3(0.0);\n"
    "    for (int i = 0; i < lightCount; ++i) {\n"
    "      vec3 q = lightPos[i].xyz - eye;\n"
    "      float t = clamp(dot(q, dir), 0.0, dist);\n"
    "      float d = length(q - dir*t);\n"
    "      scatter += lightColor[i] * (.016 * lightPos[i].w) / (1.0 + 18.0*d*d);\n"
    "    }\n"
    "    float mist = exp(-max(vWorld.y, 0.0) * 1.6) * .35;\n"
    "    float fog = 1.0 - exp(-dist * (fogDensity * (1.0 + mist)));\n"
    "    color = mix(color, fogColor * (1.0 + 4.0*flash), fog) + scatter * min(1.0, dist*.25);\n"
    "  }\n"
    "  pixel = vec4(color, alpha);\n"
    "}\n";

static const char *fullscreen_vertex_source =
    "#version 330 core\n"
    "out vec2 uv;\n"
    "void main() { vec2 q = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);\n"
    "  uv = q; gl_Position = vec4(q * 2.0 - 1.0, 0.0, 1.0); }\n";

static const char *bright_fragment_source =
    "#version 330 core\n"
    "in vec2 uv; out vec4 pixel; uniform sampler2D source; uniform vec2 texel;\n"
    "void main() {\n"
    "  vec3 c = texture(source, uv + texel*vec2(-1,-1)).rgb + texture(source, uv + texel*vec2(1,-1)).rgb\n"
    "         + texture(source, uv + texel*vec2(-1,1)).rgb + texture(source, uv + texel*vec2(1,1)).rgb;\n"
    "  c *= .25; float l = max(c.r, max(c.g, c.b));\n"
    "  pixel = vec4(c * smoothstep(.55, 1.6, l), 1.0);\n"
    "}\n";

static const char *blur_fragment_source =
    "#version 330 core\n"
    "in vec2 uv; out vec4 pixel; uniform sampler2D source; uniform vec2 direction;\n"
    "void main() {\n"
    "  vec3 c = texture(source, uv).rgb * .227;\n"
    "  c += (texture(source, uv + direction*1.385).rgb + texture(source, uv - direction*1.385).rgb) * .316;\n"
    "  c += (texture(source, uv + direction*3.231).rgb + texture(source, uv - direction*3.231).rgb) * .070;\n"
    "  pixel = vec4(c, 1.0);\n"
    "}\n";

static const char *composite_fragment_source =
    "#version 330 core\n"
    "in vec2 uv; out vec4 pixel;\n"
    "uniform sampler2D scene, bloom, bloomWide; uniform float time, damage, flash, fade, exposure, desaturate;\n"
    "float hash(vec2 q) { return fract(sin(dot(q, vec2(12.9898, 78.233))) * 43758.5453); }\n"
    "vec3 aces(vec3 x) { return clamp((x*(2.51*x + .03)) / (x*(2.43*x + .59) + .14), 0.0, 1.0); }\n"
    "void main() {\n"
    "  vec2 c = uv - .5; float r2 = dot(c, c);\n"
    "  float ca = .002 + damage*.018;\n"
    "  vec3 col = vec3(texture(scene, uv + c*ca).r, texture(scene, uv).g, texture(scene, uv - c*ca).b);\n"
    "  col += texture(bloom, uv).rgb * .55 + texture(bloomWide, uv).rgb * .45;\n"
    "  col *= exposure * (1.0 + flash*.6);\n"
    "  col = aces(col);\n"
    "  col = sqrt(col);\n"
    "  float l = dot(col, vec3(.299, .587, .114));\n"
    "  col = mix(col, col * vec3(.86, 1.0, 1.1), (1.0 - l) * .55);\n"
    "  col = mix(col, col * vec3(1.06, 1.0, .9), l * .35);\n"
    "  col = mix(col, vec3(l), desaturate);\n"
    "  col *= 1.0 - r2 * 1.05;\n"
    "  col = mix(col, vec3(.55, .02, .03), damage * smoothstep(.06, .42, r2) * .85);\n"
    "  col += (hash(uv * vec2(1931.0, 1087.0) + fract(time)) - .5) * .028;\n"
    "  col *= 1.0 - fade;\n"
    "  pixel = vec4(col, dot(col, vec3(.299, .587, .114)));\n"
    "}\n";

static const char *fxaa_fragment_source =
    "#version 330 core\n"
    "in vec2 uv; out vec4 pixel; uniform sampler2D source; uniform vec2 texel;\n"
    "void main() {\n"
    "  vec3 rgbM = texture(source, uv).rgb;\n"
    "  float lNW = texture(source, uv + texel*vec2(-1,-1)).a, lNE = texture(source, uv + texel*vec2(1,-1)).a;\n"
    "  float lSW = texture(source, uv + texel*vec2(-1,1)).a, lSE = texture(source, uv + texel*vec2(1,1)).a;\n"
    "  float lM = dot(rgbM, vec3(.299,.587,.114));\n"
    "  float lMin = min(lM, min(min(lNW, lNE), min(lSW, lSE)));\n"
    "  float lMax = max(lM, max(max(lNW, lNE), max(lSW, lSE)));\n"
    "  vec2 dir = vec2(-((lNW + lNE) - (lSW + lSE)), (lNW + lSW) - (lNE + lSE));\n"
    "  float reduce = max((lNW + lNE + lSW + lSE) * .03125, 1.0/128.0);\n"
    "  float rcp = 1.0 / (min(abs(dir.x), abs(dir.y)) + reduce);\n"
    "  dir = clamp(dir * rcp, vec2(-8.0), vec2(8.0)) * texel;\n"
    "  vec3 a = .5 * (texture(source, uv + dir*(1.0/3.0 - .5)).rgb + texture(source, uv + dir*(2.0/3.0 - .5)).rgb);\n"
    "  vec3 b = a*.5 + .25*(texture(source, uv - dir*.5).rgb + texture(source, uv + dir*.5).rgb);\n"
    "  float lB = dot(b, vec3(.299,.587,.114));\n"
    "  pixel = vec4((lB < lMin || lB > lMax) ? a : b, 1.0);\n"
    "}\n";

static const char *hud_vertex_source =
    "#version 330 core\n"
    "layout(location=0) in vec2 position; layout(location=1) in vec4 tint;\n"
    "uniform vec2 viewport; out vec4 shade;\n"
    "void main() { shade = tint; gl_Position = vec4(position / viewport * 2.0 - 1.0, 0.0, 1.0); }\n";

static const char *hud_fragment_source =
    "#version 330 core\n"
    "in vec4 shade; out vec4 pixel;\n"
    "void main() { pixel = shade; }\n";

/* ---------------------------------------------------------------- materials */

enum { K_FLOOR, K_CONCRETE, K_PAINT, K_HAZARD, K_STEEL, K_GRATE, K_WATER, K_EMISSIVE, K_PIPE };

/* Material ids are shared with src/desktop.lisp (+material-...+ constants). */
static const struct { float r, g, b; int kind; } materials[40] = {
    {.36f,.37f,.37f,K_FLOOR},    /* 0 floor */
    {.50f,.53f,.54f,K_CONCRETE}, /* 1 concrete, service lock */
    {.42f,.46f,.36f,K_PAINT},    /* 2 olive machinery */
    {.92f,.66f,.10f,K_HAZARD},   /* 3 hazard gate */
    {.66f,.14f,.10f,K_PAINT},    /* 4 crawler red */
    {.30f,1.0f,.72f,K_EMISSIVE}, /* 5 green signal */
    {.06f,.17f,.19f,K_WATER},    /* 6 water */
    {1.0f,.66f,.22f,K_EMISSIVE}, /* 7 amber signal */
    {.20f,.22f,.24f,K_STEEL},    /* 8 gunmetal */
    {.44f,.54f,.56f,K_CONCRETE}, /* 9 concrete, filter */
    {.58f,.46f,.38f,K_CONCRETE}, /* 10 concrete, surge */
    {.42f,.52f,.47f,K_CONCRETE}, /* 11 concrete, evacuation */
    {1.0f,.42f,.10f,K_EMISSIVE}, /* 12 orange lamp */
    {1.0f,.10f,.06f,K_EMISSIVE}, /* 13 red signal */
    {.84f,.93f,1.0f,K_EMISSIVE}, /* 14 white lamp */
    {.50f,.36f,.26f,K_PIPE},     /* 15 pipe */
    {.90f,.70f,.14f,K_PAINT},    /* 16 yellow railing */
    {.30f,.32f,.33f,K_GRATE},    /* 17 grate */
    {.30f,.85f,1.0f,K_EMISSIVE}, /* 18 additive cyan */
    {1.0f,.16f,.08f,K_EMISSIVE}, /* 19 additive red */
    {1.0f,.62f,.25f,K_EMISSIVE}, /* 20 additive spark */
    {.45f,.55f,.65f,K_EMISSIVE}, /* 21 additive rain */
    {.07f,.07f,.08f,K_PAINT},    /* 22 black rubber */
    {.30f,.32f,.34f,K_CONCRETE}, /* 23 ceiling */
    {.74f,.75f,.72f,K_PAINT},    /* 24 white enamel */
    {.16f,.32f,.52f,K_PAINT},    /* 25 blue paint */
    {.25f,.27f,.28f,K_PAINT},    /* 26 dark wreck */
    {.30f,.30f,.30f,K_STEEL},    /* 27 bright steel */
    {.10f,.11f,.12f,K_STEEL},    /* 28 black steel */
    {.10f,.25f,.27f,K_WATER},    /* 29 flood water */
    {.70f,.80f,1.0f,K_EMISSIVE}, /* 30 lightning */
    {.55f,.10f,.07f,K_PAINT},    /* 31 dark red */
    {.36f,.45f,.40f,K_CONCRETE}, /* 32 concrete, tidal locks (algae-stained) */
    {.30f,.52f,.44f,K_PIPE},     /* 33 verdigris bronze */
    {.10f,.20f,.12f,K_PAINT},    /* 34 algae slime */
    {.12f,.30f,.34f,K_PAINT},    /* 35 warden armour */
    {.17f,.23f,.13f,K_PAINT},    /* 36 eel skin, mottled olive */
    {.40f,1.0f,.85f,K_EMISSIVE}, /* 37 sea-green signal */
    {.38f,.40f,.42f,K_CONCRETE}, /* 38 concrete, storm deck */
    {.20f,.22f,.27f,K_PAINT},    /* 39 core panelling */
};

static int is_additive(int material) { return material >= 18 && material <= 21; }
static int is_translucent(int material) { return material == 6 || material == 29; }

/* -------------------------------------------------------------- GL objects */

typedef struct { float cx, cy, cz, w, h, d, yaw, material, glow; } Instance;
enum { MAX_INSTANCES = 8192 };
static Instance rounded[MAX_INSTANCES / 4];
static size_t rounded_count;
static Instance surfaces[32];
static size_t surface_count;
static float breaker_state[4];
static Instance opaque[MAX_INSTANCES], translucent[MAX_INSTANCES / 4],
    additive[MAX_INSTANCES / 2], weapon[512];
static size_t opaque_count, translucent_count, additive_count, weapon_count;
static int weapon_mode;

static GLuint scene_program, bright_program, blur_program, composite_program, fxaa_program;
static GLuint hud_program;
static GLuint cube_vao, instance_vbo, empty_vao, hud_vao, hud_vbo;
static GLuint scene_fbo, scene_color, scene_depth;
static GLuint bloom_fbo[4], bloom_tex[4];
static GLuint ldr_fbo, ldr_tex;
static int fbo_width, fbo_height;
static float render_scale = 1.0f;

static struct {
    GLint eye, right, up, look, aspect, focal, view_model, shape, breaker, time, flash, fog_density;
    GLint water_level, tide_level, torch, fog_color, ambient_sky, ambient_ground;
    GLint light_pos, light_color, light_count, albedos, kinds, right_v;
} su;

static float lights_pos[16][4], lights_color[16][3];
static int light_count;
static float frame_time, frame_flash;

typedef struct { float x, y, r, g, b, a; } HudVertex;
static HudVertex hud_vertices[16384];
static size_t hud_vertex_count;
static GLint hud_viewport;

static GLuint compile_shader(GLenum stage, const char *source) {
    GLuint shader = glCreateShader(stage);
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    GLint ready;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ready);
    if (ready) return shader;
    char log[4096];
    glGetShaderInfoLog(shader, sizeof log, NULL, log);
    fprintf(stderr, "Low Water shader: %s\n", log);
    glDeleteShader(shader);
    return 0;
}

static GLuint link_program(const char *vertex_code, const char *fragment_code) {
    GLuint vertex = compile_shader(GL_VERTEX_SHADER, vertex_code);
    GLuint fragment = compile_shader(GL_FRAGMENT_SHADER, fragment_code);
    if (!vertex || !fragment) {
        glDeleteShader(vertex);
        glDeleteShader(fragment);
        return 0;
    }
    GLuint linked = glCreateProgram();
    glAttachShader(linked, vertex);
    glAttachShader(linked, fragment);
    glLinkProgram(linked);
    glDeleteShader(vertex);
    glDeleteShader(fragment);
    GLint ready;
    glGetProgramiv(linked, GL_LINK_STATUS, &ready);
    if (ready) return linked;
    char log[4096];
    glGetProgramInfoLog(linked, sizeof log, NULL, log);
    fprintf(stderr, "Low Water renderer: %s\n", log);
    glDeleteProgram(linked);
    return 0;
}

static GLuint make_texture(int w, int h, GLenum internal, GLenum format, GLenum type) {
    GLuint texture;
    glGenTextures(1, &texture);
    glBindTexture(GL_TEXTURE_2D, texture);
    glTexImage2D(GL_TEXTURE_2D, 0, (GLint)internal, w, h, 0, format, type, NULL);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
    glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
    return texture;
}

static GLuint make_fbo(GLuint color_texture, GLuint depth_buffer) {
    GLuint fbo;
    glGenFramebuffers(1, &fbo);
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, color_texture, 0);
    if (depth_buffer)
        glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, depth_buffer);
    return fbo;
}

static void release_targets(void) {
    if (!scene_fbo) return;
    glDeleteFramebuffers(1, &scene_fbo);
    glDeleteTextures(1, &scene_color);
    glDeleteRenderbuffers(1, &scene_depth);
    glDeleteFramebuffers(4, bloom_fbo);
    glDeleteTextures(4, bloom_tex);
    glDeleteFramebuffers(1, &ldr_fbo);
    glDeleteTextures(1, &ldr_tex);
    scene_fbo = 0;
}

static int ensure_targets(void) {
    int w = (int)(width * render_scale), h = (int)(height * render_scale);
    if (w < 8) w = 8;
    if (h < 8) h = 8;
    if (scene_fbo && w == fbo_width && h == fbo_height) return 1;
    release_targets();
    fbo_width = w;
    fbo_height = h;
    scene_color = make_texture(w, h, GL_RGBA16F, GL_RGBA, GL_FLOAT);
    glGenRenderbuffers(1, &scene_depth);
    glBindRenderbuffer(GL_RENDERBUFFER, scene_depth);
    glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT24, w, h);
    scene_fbo = make_fbo(scene_color, scene_depth);
    for (int i = 0; i < 4; ++i) {
        int divisor = i < 2 ? 4 : 16;
        int bw = w / divisor > 1 ? w / divisor : 1, bh = h / divisor > 1 ? h / divisor : 1;
        bloom_tex[i] = make_texture(bw, bh, GL_RGBA16F, GL_RGBA, GL_FLOAT);
        bloom_fbo[i] = make_fbo(bloom_tex[i], 0);
    }
    ldr_tex = make_texture(w, h, GL_RGBA8, GL_RGBA, GL_UNSIGNED_BYTE);
    ldr_fbo = make_fbo(ldr_tex, 0);
    GLenum status = glCheckFramebufferStatus(GL_FRAMEBUFFER);
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    if (status != GL_FRAMEBUFFER_COMPLETE) {
        fprintf(stderr, "Low Water: framebuffer incomplete (0x%x)\n", status);
        return 0;
    }
    return 1;
}

static int setup_renderer(void) {
    scene_program = link_program(scene_vertex_source, scene_fragment_source);
    bright_program = link_program(fullscreen_vertex_source, bright_fragment_source);
    blur_program = link_program(fullscreen_vertex_source, blur_fragment_source);
    composite_program = link_program(fullscreen_vertex_source, composite_fragment_source);
    fxaa_program = link_program(fullscreen_vertex_source, fxaa_fragment_source);
    hud_program = link_program(hud_vertex_source, hud_fragment_source);
    if (!scene_program || !bright_program || !blur_program || !composite_program ||
        !fxaa_program || !hud_program)
        return 0;

#define U(field, name) su.field = glGetUniformLocation(scene_program, name)
    U(eye, "eye"); U(right, "rightAxis"); U(up, "upAxis"); U(look, "lookAxis");
    U(aspect, "aspect"); U(focal, "focal"); U(view_model, "viewModel"); U(shape, "shape"); U(breaker, "breaker"); U(time, "time");
    U(flash, "flash"); U(fog_density, "fogDensity"); U(water_level, "waterLevel");
    U(tide_level, "tideLevel"); U(torch, "torch"); U(fog_color, "fogColor");
    U(ambient_sky, "ambientSky"); U(ambient_ground, "ambientGround");
    U(light_pos, "lightPos"); U(light_color, "lightColor"); U(light_count, "lightCount");
    U(albedos, "albedos"); U(kinds, "kinds");
    su.right_v = glGetUniformLocation(scene_program, "rightAxisV");
#undef U
    glUseProgram(scene_program);
    float albedo[40][3];
    int kind[40];
    for (int i = 0; i < 40; ++i) {
        albedo[i][0] = materials[i].r;
        albedo[i][1] = materials[i].g;
        albedo[i][2] = materials[i].b;
        kind[i] = materials[i].kind;
    }
    glUniform3fv(su.albedos, 40, &albedo[0][0]);
    glUniform1iv(su.kinds, 40, kind);

    glGenVertexArrays(1, &cube_vao);
    glBindVertexArray(cube_vao);
    glGenBuffers(1, &instance_vbo);
    glBindBuffer(GL_ARRAY_BUFFER, instance_vbo);
    glVertexAttribPointer(0, 3, GL_FLOAT, GL_FALSE, sizeof(Instance), (const void *)0);
    glVertexAttribPointer(1, 3, GL_FLOAT, GL_FALSE, sizeof(Instance),
                          (const void *)offsetof(Instance, w));
    glVertexAttribPointer(2, 3, GL_FLOAT, GL_FALSE, sizeof(Instance),
                          (const void *)offsetof(Instance, yaw));
    for (GLuint i = 0; i < 3; ++i) {
        glEnableVertexAttribArray(i);
        glVertexAttribDivisor(i, 1);
    }

    glGenVertexArrays(1, &empty_vao);

    hud_viewport = glGetUniformLocation(hud_program, "viewport");
    glGenVertexArrays(1, &hud_vao);
    glBindVertexArray(hud_vao);
    glGenBuffers(1, &hud_vbo);
    glBindBuffer(GL_ARRAY_BUFFER, hud_vbo);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(HudVertex), NULL);
    glVertexAttribPointer(1, 4, GL_FLOAT, GL_FALSE, sizeof(HudVertex),
                          (const void *)offsetof(HudVertex, r));
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);
    glBindVertexArray(0);
    return glGetError() == GL_NO_ERROR;
}

/* ----------------------------------------------------------- window, input */

void lw_close(void) {
    if (audio) SDL_DestroyAudioStream(audio);
    if (context) {
        release_targets();
        glDeleteBuffers(1, &instance_vbo);
        glDeleteBuffers(1, &hud_vbo);
        glDeleteVertexArrays(1, &cube_vao);
        glDeleteVertexArrays(1, &empty_vao);
        glDeleteVertexArrays(1, &hud_vao);
        glDeleteProgram(scene_program);
        glDeleteProgram(bright_program);
        glDeleteProgram(blur_program);
        glDeleteProgram(composite_program);
        glDeleteProgram(fxaa_program);
        glDeleteProgram(hud_program);
        SDL_GL_DestroyContext(context);
    }
    if (window) SDL_DestroyWindow(window);
    audio = NULL;
    context = NULL;
    window = NULL;
    SDL_Quit();
}

int lw_open(int smoke, int requested_interval) {
    smoke_mode = smoke;
    if (!SDL_Init(SDL_INIT_VIDEO)) goto failure;
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE);
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
    SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
    window = SDL_CreateWindow("Low Water", smoke ? 960 : 1280, smoke ? 540 : 720,
                              SDL_WINDOW_OPENGL | SDL_WINDOW_RESIZABLE);
    if (!window) goto failure;
    context = SDL_GL_CreateContext(window);
    if (!context) goto failure;
    if (!load_gl_functions()) goto failure;
    if (!setup_renderer()) {
        SDL_SetError("OpenGL renderer initialization failed");
        goto failure;
    }
    bool interval_set = SDL_GL_SetSwapInterval(requested_interval);
    int swap_interval = interval_set ? requested_interval : 0;
    int observed_interval;
    if (SDL_GL_GetSwapInterval(&observed_interval)) swap_interval = observed_interval;
    if (swap_interval != requested_interval) {
        fprintf(stderr, "Low Water: requested swap interval %d, active interval %d\n",
                requested_interval, swap_interval);
    }
    if (SDL_InitSubSystem(SDL_INIT_AUDIO)) {
        SDL_AudioSpec spec = { SDL_AUDIO_F32, 2, 48000 };
        audio = SDL_OpenAudioDeviceStream(SDL_AUDIO_DEVICE_DEFAULT_PLAYBACK,
                                          &spec, NULL, NULL);
    }
    if (!audio) {
        fprintf(stderr, "Low Water audio unavailable: %s\n", SDL_GetError());
        if (smoke) goto failure;
    }
    return swap_interval == 0 ? 1 : 2;
failure:
    fprintf(stderr, "Low Water platform initialization failed: %s\n", SDL_GetError());
    lw_close();
    return 0;
}

int lw_capture_mouse(int capture) {
    if (smoke_mode) return 1;
    return SDL_SetWindowRelativeMouseMode(window, capture != 0);
}

void lw_print_graphics_info(void) {
    const SDL_DisplayMode *mode = SDL_GetCurrentDisplayMode(SDL_GetDisplayForWindow(window));
    int pixel_width = 0, pixel_height = 0;
    SDL_GetWindowSizeInPixels(window, &pixel_width, &pixel_height);
    printf("SDL video driver: %s, window: %dx%d", SDL_GetCurrentVideoDriver(),
           pixel_width, pixel_height);
    if (mode && mode->refresh_rate > 0.0f) printf(", desktop: %.2f Hz", mode->refresh_rate);
    printf("\nOpenGL: %s, renderer: %s\n", glGetString(GL_VERSION), glGetString(GL_RENDERER));
    fflush(stdout);
}

/* Bit order matches WINDOW-EVENT-NAMES in the timing report. */
static unsigned int window_event_bit(Uint32 type) {
    switch (type) {
    case SDL_EVENT_WINDOW_FOCUS_LOST: return 1u << 0;
    case SDL_EVENT_WINDOW_FOCUS_GAINED: return 1u << 1;
    case SDL_EVENT_WINDOW_MINIMIZED: return 1u << 2;
    case SDL_EVENT_WINDOW_RESTORED: return 1u << 3;
    case SDL_EVENT_WINDOW_OCCLUDED: return 1u << 4;
    case SDL_EVENT_WINDOW_EXPOSED: return 1u << 5;
    case SDL_EVENT_WINDOW_RESIZED:
    case SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED: return 1u << 6;
    case SDL_EVENT_WINDOW_DISPLAY_CHANGED:
    case SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED: return 1u << 7;
    default: return 0;
    }
}

unsigned int lw_window_events(void) { return window_events; }

/* Input bits are decoded by src/desktop.lisp (+input-...+ constants). */
int lw_poll(void) {
    SDL_Event event;
    int input = 0;
    mouse_x = mouse_y = 0.0f;
    window_events = 0;
    while (SDL_PollEvent(&event)) {
        window_events |= window_event_bit(event.type);
        if (event.type == SDL_EVENT_QUIT) input |= 1 << 7;
        if (event.type == SDL_EVENT_WINDOW_FOCUS_LOST) input |= 1 << 22;
        if (event.type == SDL_EVENT_MOUSE_MOTION) {
            mouse_x += event.motion.xrel;
            mouse_y += event.motion.yrel;
        }
        if (event.type == SDL_EVENT_MOUSE_BUTTON_DOWN) {
            if (event.button.button == SDL_BUTTON_LEFT) input |= (1 << 4) | (1 << 18);
        }
        if (event.type == SDL_EVENT_KEY_DOWN && !event.key.repeat) {
            switch (event.key.scancode) {
            case SDL_SCANCODE_E: input |= 1 << 5; break;
            case SDL_SCANCODE_R: input |= 1 << 6; break;
            case SDL_SCANCODE_1: input |= 1 << 8; break;
            case SDL_SCANCODE_2: input |= 1 << 9; break;
            case SDL_SCANCODE_BACKSPACE: input |= 1 << 10; break;
            case SDL_SCANCODE_SPACE: input |= 1 << 13; break;
            case SDL_SCANCODE_ESCAPE: input |= 1 << 15; break;
            case SDL_SCANCODE_3: input |= 1 << 16; break;
            case SDL_SCANCODE_4: input |= 1 << 27; break;
            case SDL_SCANCODE_RETURN:
            case SDL_SCANCODE_KP_ENTER: input |= 1 << 17; break;
            case SDL_SCANCODE_Q: input |= 1 << 19; break;
            case SDL_SCANCODE_UP: input |= 1 << 20; break;
            case SDL_SCANCODE_DOWN: input |= 1 << 21; break;
            case SDL_SCANCODE_LEFT: input |= 1 << 25; break;
            case SDL_SCANCODE_RIGHT: input |= 1 << 26; break;
            case SDL_SCANCODE_F11:
                SDL_SetWindowFullscreen(window,
                    !(SDL_GetWindowFlags(window) & SDL_WINDOW_FULLSCREEN));
                break;
            default: break;
            }
        }
        if (event.type == SDL_EVENT_MOUSE_WHEEL && event.wheel.y != 0.0f)
            input |= event.wheel.y > 0 ? 1 << 23 : 1 << 24;
    }
    const bool *keys = SDL_GetKeyboardState(NULL);
    if (keys[SDL_SCANCODE_W]) input |= 1;
    if (keys[SDL_SCANCODE_S]) input |= 2;
    if (keys[SDL_SCANCODE_D]) input |= 4;
    if (keys[SDL_SCANCODE_A]) input |= 8;
    if (keys[SDL_SCANCODE_LSHIFT] || keys[SDL_SCANCODE_RSHIFT]) input |= 1 << 11;
    if (keys[SDL_SCANCODE_LCTRL] || keys[SDL_SCANCODE_RCTRL] || keys[SDL_SCANCODE_C])
        input |= 1 << 12;
    SDL_MouseButtonFlags buttons = SDL_GetMouseState(NULL, NULL);
    if (buttons & SDL_BUTTON_LMASK) input |= 1 << 4;
    if (buttons & SDL_BUTTON_RMASK) input |= 1 << 14;
    return input;
}

float lw_mouse_x(void) { return mouse_x; }
float lw_mouse_y(void) { return mouse_y; }
int lw_width(void) { return width; }
int lw_height(void) { return height; }
void lw_set_render_scale(float scale) {
    render_scale = scale < .2f ? .2f : (scale > 1.0f ? 1.0f : scale);
}

/* ------------------------------------------------------------------- scene */

static const struct { float fog[3], sky[3], ground[3], density, tide; } themes[] = {
    {{0.016f,0.026f,0.034f}, {0.087f,0.109f,0.131f}, {0.043f,0.043f,0.046f}, .055f, 1.05f},
    {{0.012f,0.030f,0.036f}, {0.072f,0.123f,0.138f}, {0.038f,0.049f,0.049f}, .060f, 1.25f},
    {{0.034f,0.020f,0.014f}, {0.131f,0.094f,0.072f}, {0.052f,0.038f,0.032f}, .065f, 1.40f},
    {{0.016f,0.034f,0.026f}, {0.080f,0.131f,0.104f}, {0.041f,0.052f,0.043f}, .055f, 0.90f},
    {{0.010f,0.012f,0.018f}, {0.043f,0.049f,0.067f}, {0.017f,0.017f,0.023f}, .050f, 1.05f},
    {{0.010f,0.032f,0.030f}, {0.060f,0.128f,0.120f}, {0.030f,0.048f,0.042f}, .062f, 1.60f}, /* 5 tidal locks */
    {{0.030f,0.036f,0.046f}, {0.150f,0.165f,0.190f}, {0.050f,0.052f,0.058f}, .040f, 0.70f}, /* 6 storm deck */
    {{0.020f,0.014f,0.030f}, {0.080f,0.070f,0.120f}, {0.030f,0.026f,0.040f}, .055f, 1.20f}, /* 7 control core */
};
static float cam[3], cam_right[3], cam_up[3], cam_look[3], cam_focal, cam_aspect;
static int scene_theme;
static float scene_water, scene_torch;

void lw_begin(float x, float y, float z, float yaw, float pitch, float zoom, int theme,
              float time, float flash, float water_level, float torch) {
    SDL_GetWindowSizeInPixels(window, &width, &height);
    float sy = sinf(yaw), cy = cosf(yaw), sp = sinf(pitch), cp = cosf(pitch);
    cam[0] = x; cam[1] = y; cam[2] = z;
    cam_right[0] = cy; cam_right[1] = 0; cam_right[2] = sy;
    cam_up[0] = -sy * sp; cam_up[1] = cp; cam_up[2] = cy * sp;
    cam_look[0] = sy * cp; cam_look[1] = sp; cam_look[2] = -cy * cp;
    cam_focal = 1.43f + zoom * .60f;
    cam_aspect = (float)width / (float)(height > 0 ? height : 1);
    scene_theme = theme < 0 || theme > 7 ? 0 : theme;
    frame_time = time;
    frame_flash = flash;
    scene_water = water_level;
    scene_torch = torch;
    light_count = 0;
    opaque_count = translucent_count = additive_count = weapon_count = rounded_count = surface_count = 0;
    breaker_state[3] = 0.0f;
    weapon_mode = 0;
}

void lw_light(float x, float y, float z, float radius, float r, float g, float b) {
    if (light_count >= 16) return;
    lights_pos[light_count][0] = x;
    lights_pos[light_count][1] = y;
    lights_pos[light_count][2] = z;
    lights_pos[light_count][3] = radius;
    lights_color[light_count][0] = r;
    lights_color[light_count][1] = g;
    lights_color[light_count][2] = b;
    ++light_count;
}

void lw_box(float x, float y, float z, float w, float h, float d, float yaw, int material,
            float glow) {
    if (material < 0 || material >= 40) material = 0;
    Instance instance = {x, y, z, w, h, d, yaw, (float)material, glow};
    if (weapon_mode) {
        if (weapon_count < sizeof weapon / sizeof weapon[0]) weapon[weapon_count++] = instance;
    } else if (is_additive(material)) {
        if (additive_count < sizeof additive / sizeof additive[0]) additive[additive_count++] = instance;
    } else if (is_translucent(material)) {
        if (translucent_count < sizeof translucent / sizeof translucent[0])
            translucent[translucent_count++] = instance;
    } else if (opaque_count < MAX_INSTANCES) {
        opaque[opaque_count++] = instance;
    }
}

/* A smooth ellipsoid with the same placement as lw_box: centre, full size, yaw. */
void lw_ellipsoid(float x, float y, float z, float w, float h, float d, float yaw, int material,
                  float glow) {
    if (material < 0 || material >= 40) material = 0;
    Instance instance = {x, y, z, w, h, d, yaw, (float)material, glow};
    if (rounded_count < sizeof rounded / sizeof rounded[0]) rounded[rounded_count++] = instance;
}

/* A water surface: an AMP-high Gerstner swell over a W x D patch centred at X Y
   Z. BREAKING carries the breaking wave set by lw_set_breaker. OPACITY scales
   the water's alpha, as negative glow does for boxes. */
void lw_water(float x, float y, float z, float w, float amp, float d, int breaking, int material,
              float opacity) {
    if (material < 0 || material >= 40) material = 0;
    Instance instance = {x, y, z, w, amp, d, breaking ? 1.0f : 0.0f, (float)material, -opacity};
    if (surface_count < sizeof surfaces / sizeof surfaces[0]) surfaces[surface_count++] = instance;
}

void lw_set_breaker(float front, float direction, float height, int active) {
    breaker_state[0] = front; breaker_state[1] = direction;
    breaker_state[2] = height; breaker_state[3] = active ? 1.0f : 0.0f;
}

void lw_begin_weapon(void) { weapon_mode = 1; }
void lw_end_weapon(void) { weapon_mode = 0; }

static void draw_shapes(const Instance *instances, size_t count, int vertices) {
    if (!count) return;
    glBufferData(GL_ARRAY_BUFFER, (GLsizeiptr)(count * sizeof(Instance)), instances, GL_STREAM_DRAW);
    glDrawArraysInstanced(GL_TRIANGLES, 0, vertices, (GLsizei)count);
}

static void draw_instances(const Instance *instances, size_t count) {
    draw_shapes(instances, count, 36);
}

static void fullscreen_pass(GLuint program, GLuint fbo, int w, int h) {
    glBindFramebuffer(GL_FRAMEBUFFER, fbo);
    glViewport(0, 0, w, h);
    glUseProgram(program);
    glBindVertexArray(empty_vao);
    glDrawArrays(GL_TRIANGLES, 0, 3);
}

static void bind_texture(GLuint program, const char *name, int unit, GLuint texture) {
    glActiveTexture(GL_TEXTURE0 + unit);
    glBindTexture(GL_TEXTURE_2D, texture);
    glUniform1i(glGetUniformLocation(program, name), unit);
}

static int last_scene_ok = 1;

/* Draw the submitted scene and post-process it into the window. */
void lw_end_scene(float damage, float fade, float exposure, float desaturate) {
    if (width <= 0 || height <= 0 || !ensure_targets()) return;
    glBindFramebuffer(GL_FRAMEBUFFER, scene_fbo);
    glViewport(0, 0, fbo_width, fbo_height);
    const float *fog = themes[scene_theme].fog;
    glClearColor(fog[0], fog[1], fog[2], 1.0f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    glEnable(GL_DEPTH_TEST);
    glEnable(GL_CULL_FACE);
    glCullFace(GL_BACK);
    glFrontFace(GL_CCW);
    glDisable(GL_BLEND);

    glUseProgram(scene_program);
    glUniform3fv(su.eye, 1, cam);
    glUniform3fv(su.right, 1, cam_right);
    glUniform3fv(su.up, 1, cam_up);
    glUniform3fv(su.look, 1, cam_look);
    glUniform3fv(su.right_v, 1, cam_right);
    glUniform1f(su.aspect, cam_aspect);
    glUniform1f(su.focal, cam_focal);
    glUniform1i(su.view_model, 0);
    glUniform1f(su.time, frame_time);
    glUniform1f(su.flash, frame_flash);
    glUniform1f(su.fog_density, themes[scene_theme].density);
    glUniform1f(su.water_level, scene_water);
    glUniform1f(su.tide_level, themes[scene_theme].tide);
    glUniform1f(su.torch, scene_torch);
    glUniform3fv(su.fog_color, 1, fog);
    glUniform3fv(su.ambient_sky, 1, themes[scene_theme].sky);
    glUniform3fv(su.ambient_ground, 1, themes[scene_theme].ground);
    glUniform4fv(su.light_pos, 16, &lights_pos[0][0]);
    glUniform3fv(su.light_color, 16, &lights_color[0][0]);
    glUniform1i(su.light_count, light_count);
    glBindVertexArray(cube_vao);
    glBindBuffer(GL_ARRAY_BUFFER, instance_vbo);
    draw_instances(opaque, opaque_count);
    if (rounded_count) {
        glUniform1i(su.shape, 1);
        draw_shapes(rounded, rounded_count, 20 * 12 * 6);
        glUniform1i(su.shape, 0);
    }

    glEnable(GL_BLEND);
    glDepthMask(GL_FALSE);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    draw_instances(translucent, translucent_count);
    if (surface_count) {
        glUniform4fv(su.breaker, 1, breaker_state);
        glUniform1i(su.shape, 2);
        glDisable(GL_CULL_FACE); /* water is seen from above and, underwater, from below */
        draw_shapes(surfaces, surface_count, 96 * 96 * 6);
        glEnable(GL_CULL_FACE);
        glUniform1i(su.shape, 0);
    }
    glBlendFunc(GL_ONE, GL_ONE);
    glDisable(GL_CULL_FACE);
    draw_instances(additive, additive_count);
    glDepthMask(GL_TRUE);
    glDisable(GL_BLEND);

    if (weapon_count) {
        glEnable(GL_CULL_FACE);
        glClear(GL_DEPTH_BUFFER_BIT);
        glUniform1i(su.view_model, 1);
        glUniform1f(su.torch, 0.0f);
        draw_instances(weapon, weapon_count);
        glUniform1i(su.view_model, 0);
    }
    glDisable(GL_CULL_FACE);
    glDisable(GL_DEPTH_TEST);

    last_scene_ok = glGetError() == GL_NO_ERROR;

    /* Bloom: threshold at quarter resolution, then two blur radii. */
    int bw = fbo_width / 4 > 1 ? fbo_width / 4 : 1, bh = fbo_height / 4 > 1 ? fbo_height / 4 : 1;
    int ww = fbo_width / 16 > 1 ? fbo_width / 16 : 1, wh = fbo_height / 16 > 1 ? fbo_height / 16 : 1;
    glUseProgram(bright_program);
    bind_texture(bright_program, "source", 0, scene_color);
    glUniform2f(glGetUniformLocation(bright_program, "texel"), 1.0f / fbo_width, 1.0f / fbo_height);
    fullscreen_pass(bright_program, bloom_fbo[0], bw, bh);
    glUseProgram(blur_program);
    GLint direction = glGetUniformLocation(blur_program, "direction");
    bind_texture(blur_program, "source", 0, bloom_tex[0]);
    glUniform2f(direction, 1.0f / bw, 0.0f);
    fullscreen_pass(blur_program, bloom_fbo[1], bw, bh);
    bind_texture(blur_program, "source", 0, bloom_tex[1]);
    glUniform2f(direction, 0.0f, 1.0f / bh);
    fullscreen_pass(blur_program, bloom_fbo[0], bw, bh);
    bind_texture(blur_program, "source", 0, bloom_tex[0]);
    glUniform2f(direction, 1.0f / ww, 0.0f);
    fullscreen_pass(blur_program, bloom_fbo[3], ww, wh);
    bind_texture(blur_program, "source", 0, bloom_tex[3]);
    glUniform2f(direction, 0.0f, 1.0f / wh);
    fullscreen_pass(blur_program, bloom_fbo[2], ww, wh);

    glUseProgram(composite_program);
    bind_texture(composite_program, "scene", 0, scene_color);
    bind_texture(composite_program, "bloom", 1, bloom_tex[0]);
    bind_texture(composite_program, "bloomWide", 2, bloom_tex[2]);
    glUniform1f(glGetUniformLocation(composite_program, "time"), frame_time);
    glUniform1f(glGetUniformLocation(composite_program, "damage"), damage);
    glUniform1f(glGetUniformLocation(composite_program, "flash"), frame_flash);
    glUniform1f(glGetUniformLocation(composite_program, "fade"), fade);
    glUniform1f(glGetUniformLocation(composite_program, "exposure"), exposure);
    glUniform1f(glGetUniformLocation(composite_program, "desaturate"), desaturate);
    fullscreen_pass(composite_program, ldr_fbo, fbo_width, fbo_height);

    glUseProgram(fxaa_program);
    bind_texture(fxaa_program, "source", 0, ldr_tex);
    glUniform2f(glGetUniformLocation(fxaa_program, "texel"), 1.0f / fbo_width, 1.0f / fbo_height);
    fullscreen_pass(fxaa_program, 0, width, height);
    glActiveTexture(GL_TEXTURE0);
}

/* --------------------------------------------------------------------- HUD */

static void hud_flush(void) {
    if (!hud_vertex_count) return;
    glBufferData(GL_ARRAY_BUFFER, (GLsizeiptr)(hud_vertex_count * sizeof(HudVertex)),
                 hud_vertices, GL_STREAM_DRAW);
    glDrawArrays(GL_TRIANGLES, 0, (GLsizei)hud_vertex_count);
    hud_vertex_count = 0;
}

void lw_hud_begin(void) {
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glViewport(0, 0, width, height);
    glDisable(GL_DEPTH_TEST);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glUseProgram(hud_program);
    glBindVertexArray(hud_vao);
    glBindBuffer(GL_ARRAY_BUFFER, hud_vbo);
    glUniform2f(hud_viewport, (float)width, (float)height);
}

void lw_hud_end(void) {
    hud_flush();
    glDisable(GL_BLEND);
    glBindVertexArray(0);
}

/* A rectangle with a vertical gradient; y grows upward from the bottom edge. */
void lw_hud_gradient(float x, float y, float w, float h, float r0, float g0, float b0, float a0,
                     float r1, float g1, float b1, float a1) {
    if (hud_vertex_count + 6 > sizeof hud_vertices / sizeof hud_vertices[0]) hud_flush();
    const HudVertex bl = {x, y, r0, g0, b0, a0}, br = {x + w, y, r0, g0, b0, a0};
    const HudVertex tl = {x, y + h, r1, g1, b1, a1}, tr = {x + w, y + h, r1, g1, b1, a1};
    hud_vertices[hud_vertex_count++] = bl;
    hud_vertices[hud_vertex_count++] = br;
    hud_vertices[hud_vertex_count++] = tl;
    hud_vertices[hud_vertex_count++] = tl;
    hud_vertices[hud_vertex_count++] = br;
    hud_vertices[hud_vertex_count++] = tr;
}

void lw_hud_rect(float x, float y, float w, float h, float r, float g, float b, float a) {
    lw_hud_gradient(x, y, w, h, r, g, b, a, r, g, b, a);
}

/* Five-by-seven glyphs, most significant bit at the left edge, top row first. */
static const char glyph_chars[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,:;!?-/'%+()<>*#\"_=";
static const unsigned char glyphs[][7] = {
    {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30}, {14,17,16,16,16,17,14},
    {30,17,17,17,17,17,30}, {31,16,16,30,16,16,31}, {31,16,16,30,16,16,16},
    {14,17,16,23,17,17,15}, {17,17,17,31,17,17,17}, {14,4,4,4,4,4,14},
    {7,2,2,2,18,18,12},     {17,18,20,24,20,18,17}, {16,16,16,16,16,16,31},
    {17,27,21,21,17,17,17}, {17,25,21,19,17,17,17}, {14,17,17,17,17,17,14},
    {30,17,17,30,16,16,16}, {14,17,17,17,21,18,13}, {30,17,17,30,20,18,17},
    {15,16,16,14,1,1,30},   {31,4,4,4,4,4,4},       {17,17,17,17,17,17,14},
    {17,17,17,17,17,10,4},  {17,17,17,21,21,27,17}, {17,17,10,4,10,17,17},
    {17,17,10,4,4,4,4},     {31,1,2,4,8,16,31},
    {14,17,19,21,25,17,14}, {4,12,4,4,4,4,14},      {14,17,1,2,4,8,31},
    {30,1,1,14,1,1,30},     {2,6,10,18,31,2,2},     {31,16,16,30,1,1,30},
    {14,16,16,30,17,17,14}, {31,1,2,4,8,8,8},       {14,17,17,14,17,17,14},
    {14,17,17,15,1,1,14},
    {0,0,0,0,0,12,12},      {0,0,0,0,12,4,8},       {0,12,12,0,12,12,0},
    {0,12,12,0,12,4,8},     {4,4,4,4,4,0,4},        {14,17,1,2,4,0,4},
    {0,0,0,31,0,0,0},       {1,1,2,4,8,16,16},      {4,4,8,0,0,0,0},
    {24,25,2,4,8,19,3},     {0,4,4,31,4,4,0},       {2,4,8,8,8,4,2},
    {8,4,2,2,2,4,8},        {2,4,8,16,8,4,2},       {8,4,2,1,2,4,8},
    {0,21,14,31,14,21,0},   {10,10,31,10,31,10,10}, {10,10,0,0,0,0,0},
    {0,0,0,0,0,0,31},       {0,0,31,0,31,0,0},
};

static int glyph_index(char c) {
    if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
    const char *found = c ? strchr(glyph_chars, c) : NULL;
    return found ? (int)(found - glyph_chars) : -1;
}

/* Draw text with its baseline-left corner at (x, y); returns the advance width. */
float lw_hud_text(float x, float y, float scale, const char *text, float r, float g, float b,
                  float a) {
    float start = x;
    for (; *text; ++text, x += 6 * scale) {
        int index = glyph_index(*text);
        if (index < 0) continue;
        const unsigned char *glyph = glyphs[index];
        for (int row = 0; row < 7; ++row) {
            int col = 0;
            while (col < 5) {
                if (!(glyph[row] & (16 >> col))) {
                    ++col;
                    continue;
                }
                int run = col++;
                while (col < 5 && (glyph[row] & (16 >> col))) ++col;
                lw_hud_rect(x + run * scale, y + (6 - row) * scale, (col - run) * scale, scale,
                            r, g, b, a);
            }
        }
    }
    return x - start;
}

/* ------------------------------------------------------ checks and capture */

int lw_read_pixel(int x, int y) {
    unsigned char pixel[4] = {0, 0, 0, 0};
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
    if (glGetError() != GL_NO_ERROR) return -1;
    return pixel[0] << 16 | pixel[1] << 8 | pixel[2];
}

int lw_scene_ok(void) { return last_scene_ok; }

int lw_screenshot(const char *path) {
    if (width <= 0 || height <= 0) return 0;
    size_t row = (size_t)width * 3;
    unsigned char *pixels = SDL_malloc(row * (size_t)height);
    if (!pixels) return 0;
    glBindFramebuffer(GL_FRAMEBUFFER, 0);
    glPixelStorei(GL_PACK_ALIGNMENT, 1);
    glReadPixels(0, 0, width, height, GL_RGB, GL_UNSIGNED_BYTE, pixels);
    FILE *file = fopen(path, "wb");
    int ok = file != NULL;
    if (file) {
        fprintf(file, "P6\n%d %d\n255\n", width, height);
        for (int y = height - 1; y >= 0; --y)
            if (fwrite(pixels + row * (size_t)y, 1, row, file) != row) ok = 0;
        fclose(file);
    }
    SDL_free(pixels);
    return ok;
}

void lw_finish_drawing(void) { glFinish(); }

int lw_present(void) { return SDL_GL_SwapWindow(window); }
unsigned long long lw_ticks_ns(void) { return SDL_GetTicksNS(); }
void lw_delay_ns(unsigned long long delay) { SDL_DelayPrecise(delay); }
int lw_audio_queued(void) { return audio ? SDL_GetAudioStreamQueued(audio) : -1; }
int lw_audio_push(const float *pcm, int bytes) {
    return audio && SDL_PutAudioStreamData(audio, pcm, bytes) &&
           SDL_ResumeAudioStreamDevice(audio);
}
