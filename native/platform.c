#define GL_GLEXT_PROTOTYPES
#include <SDL3/SDL.h>
#include <GL/gl.h>
#include <math.h>
#include <stdio.h>
#include <stddef.h>
#include <string.h>

static SDL_Window *window;
static SDL_GLContext context;
static SDL_AudioStream *audio;
static GLuint program, vao;
static GLuint hud_program, hud_vao, hud_vbo;
static GLint hud_viewport;
typedef struct { float x, y, r, g, b; } HudVertex;
static HudVertex hud_vertices[4096];
static size_t hud_vertex_count;
static GLint eye, right_axis, up_axis, look_axis, aspect, center, size, color, view_model, zoom;
static GLint air_color, surface_kind, surface_time;
static int width, height;
static float mouse_x, mouse_y;
static unsigned int window_events;

static const char *vertex_source =
    "#version 330 core\n"
    "uniform vec3 eye, rightAxis, upAxis, lookAxis, center, size;\n"
    "uniform float aspect, zoom; uniform int viewModel;\n"
    "out float shade, distanceFromEye; out vec3 world;\n"
    "const vec3 p[8] = vec3[8](vec3(-1,-1,-1),vec3(1,-1,-1),"
    "vec3(1,1,-1),vec3(-1,1,-1),vec3(-1,-1,1),vec3(1,-1,1),"
    "vec3(1,1,1),vec3(-1,1,1));\n"
    "const int corners[36] = int[36](0,1,2,0,2,3,4,7,6,4,6,5,"
    "0,3,7,0,7,4,1,5,6,1,6,2,0,4,5,0,5,1,3,2,6,3,6,7);\n"
    "const float light[6] = float[6](.62,.80,.59,.72,.44,1.0);\n"
    "void main() {\n"
    "  world = center + p[corners[gl_VertexID]] * size * .5;\n"
    "  vec3 point = world - eye;\n"
    "  vec3 view = viewModel != 0 ? world : vec3(dot(point,rightAxis),dot(point,upAxis),dot(point,lookAxis));\n"
    "  float depth = view.z;\n"
    "  float focal = viewModel != 0 ? 1.43 : 1.43 + zoom * 0.60;\n"
    "  gl_Position = vec4(view.x*focal/aspect,"
    "      view.y*focal, 1.002*depth-.1001, depth);\n"
    "  shade = light[gl_VertexID / 6]; distanceFromEye = depth;\n"
    "}\n";

static const char *fragment_source =
    "#version 330 core\n"
    "uniform vec3 color, airColor; uniform int surfaceKind, viewModel;\n"
    "uniform float surfaceTime;\n"
    "in float shade, distanceFromEye; in vec3 world; out vec4 pixel;\n"
    "void main() {\n"
    "  vec3 edge = step(vec3(.975),fract(world));\n"
    "  float seam = max(edge.x,max(edge.y,edge.z));\n"
    "  float grain = fract(dot(floor(world * 33.0), vec3(.187,.543,.791)));\n"
    "  vec3 lit = color * shade * (.91 + .12 * grain - .16 * seam);\n"
    "  if (surfaceKind == 6) {\n"
    "    float ripple = sin(world.x * 2.1 + sin(world.z * 2.3 + surfaceTime) + surfaceTime * 1.8);\n"
    "    lit = color * (.72 + .24 * ripple) + vec3(.07,.12,.12) * smoothstep(.88, 1.0, abs(ripple));\n"
    "  } else if (surfaceKind == 3) {\n"
    "    float stripe = step(.52, fract((world.x + world.y) * 1.7));\n"
    "    float band = step(.20, world.y) - step(.54, world.y);\n"
    "    lit *= 1.0 - .58 * stripe * band;\n"
    "  } else if (surfaceKind == 5 || surfaceKind == 7 || surfaceKind == 12) {\n"
    "    lit = color * (.79 + .20 * shade);\n"
    "  }\n"
    "  float haze = viewModel == 0 ? smoothstep(3.0, 43.0, distanceFromEye) * .75 : 0.0;\n"
    "  pixel = vec4(mix(lit, airColor, haze), 1.0);\n"
    "}\n";

static const char *hud_vertex_source =
    "#version 330 core\n"
    "layout(location=0) in vec2 position; layout(location=1) in vec3 tint;\n"
    "uniform vec2 viewport; out vec3 shade;\n"
    "void main() { shade = tint; gl_Position = vec4(position / viewport * 2.0 - 1.0, 0.0, 1.0); }\n";

static const char *hud_fragment_source =
    "#version 330 core\n"
    "in vec3 shade; out vec4 pixel;\n"
    "void main() { pixel = vec4(shade, 1.0); }\n";

static GLuint compile_shader(GLenum stage, const char *source) {
    GLuint shader = glCreateShader(stage);
    glShaderSource(shader, 1, &source, NULL);
    glCompileShader(shader);
    GLint ready;
    glGetShaderiv(shader, GL_COMPILE_STATUS, &ready);
    if (ready) return shader;
    char log[2048];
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
    char log[2048];
    glGetProgramInfoLog(linked, sizeof log, NULL, log);
    fprintf(stderr, "Low Water renderer: %s\n", log);
    glDeleteProgram(linked);
    return 0;
}

static int setup_renderer(void) {
    program = link_program(vertex_source, fragment_source);
    hud_program = link_program(hud_vertex_source, hud_fragment_source);
    if (!program || !hud_program) return 0;

    hud_viewport = glGetUniformLocation(hud_program, "viewport");
    glGenVertexArrays(1, &hud_vao);
    glBindVertexArray(hud_vao);
    glGenBuffers(1, &hud_vbo);
    glBindBuffer(GL_ARRAY_BUFFER, hud_vbo);
    glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, sizeof(HudVertex), NULL);
    glVertexAttribPointer(1, 3, GL_FLOAT, GL_FALSE, sizeof(HudVertex),
                          (const void *)offsetof(HudVertex, r));
    glEnableVertexAttribArray(0);
    glEnableVertexAttribArray(1);

    eye = glGetUniformLocation(program, "eye");
    right_axis = glGetUniformLocation(program, "rightAxis");
    up_axis = glGetUniformLocation(program, "upAxis");
    look_axis = glGetUniformLocation(program, "lookAxis");
    aspect = glGetUniformLocation(program, "aspect");
    view_model = glGetUniformLocation(program, "viewModel");
    zoom = glGetUniformLocation(program, "zoom");
    air_color = glGetUniformLocation(program, "airColor");
    surface_kind = glGetUniformLocation(program, "surfaceKind");
    surface_time = glGetUniformLocation(program, "surfaceTime");
    center = glGetUniformLocation(program, "center");
    size = glGetUniformLocation(program, "size");
    color = glGetUniformLocation(program, "color");
    glGenVertexArrays(1, &vao);
    glBindVertexArray(vao);
    glUseProgram(program);
    glEnable(GL_DEPTH_TEST);
    return glGetError() == GL_NO_ERROR;
}

void lw_close(void) {
    if (audio) SDL_DestroyAudioStream(audio);
    if (context) {
        glDeleteBuffers(1, &hud_vbo);
        glDeleteVertexArrays(1, &hud_vao);
        glDeleteProgram(hud_program);
        glDeleteVertexArrays(1, &vao);
        glDeleteProgram(program);
        SDL_GL_DestroyContext(context);
    }
    if (window) SDL_DestroyWindow(window);
    audio = NULL;
    context = NULL;
    window = NULL;
    vao = program = hud_vao = hud_program = hud_vbo = 0;
    SDL_Quit();
}

int lw_open(int smoke, int requested_interval) {
    if (!SDL_Init(SDL_INIT_VIDEO)) goto failure;
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MAJOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_MINOR_VERSION, 3);
    SDL_GL_SetAttribute(SDL_GL_CONTEXT_PROFILE_MASK, SDL_GL_CONTEXT_PROFILE_CORE);
    SDL_GL_SetAttribute(SDL_GL_DEPTH_SIZE, 24);
    SDL_GL_SetAttribute(SDL_GL_DOUBLEBUFFER, 1);
    window = SDL_CreateWindow("Low Water", 960, 540,
                              SDL_WINDOW_OPENGL | SDL_WINDOW_RESIZABLE);
    if (!window) goto failure;
    context = SDL_GL_CreateContext(window);
    if (!context) goto failure;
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
    if (!smoke && !SDL_SetWindowRelativeMouseMode(window, true)) goto failure;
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

int lw_poll(void) {
    SDL_Event event;
    int input = 0;
    mouse_x = mouse_y = 0.0f;
    window_events = 0;
    while (SDL_PollEvent(&event)) {
        window_events |= window_event_bit(event.type);
        if (event.type == SDL_EVENT_QUIT) input |= 128;
        if (event.type == SDL_EVENT_MOUSE_MOTION) {
            mouse_x += event.motion.xrel;
            mouse_y += event.motion.yrel;
        }
        if (event.type == SDL_EVENT_MOUSE_BUTTON_DOWN &&
            event.button.button == SDL_BUTTON_LEFT) input |= 16;
        if (event.type == SDL_EVENT_KEY_DOWN && !event.key.repeat) {
            if (event.key.scancode == SDL_SCANCODE_E) input |= 32;
            if (event.key.scancode == SDL_SCANCODE_R) input |= 64;
            if (event.key.scancode == SDL_SCANCODE_1) input |= 256;
            if (event.key.scancode == SDL_SCANCODE_2) input |= 512;
            if (event.key.scancode == SDL_SCANCODE_BACKSPACE) input |= 1024;
            if (event.key.scancode == SDL_SCANCODE_SPACE) input |= 8192;
            if (event.key.scancode == SDL_SCANCODE_ESCAPE) input |= 128;
        }
    }
    const bool *keys = SDL_GetKeyboardState(NULL);
    if (keys[SDL_SCANCODE_W]) input |= 1;
    if (keys[SDL_SCANCODE_S]) input |= 2;
    if (keys[SDL_SCANCODE_D]) input |= 4;
    if (keys[SDL_SCANCODE_A]) input |= 8;
    if (keys[SDL_SCANCODE_LSHIFT] || keys[SDL_SCANCODE_RSHIFT]) input |= 2048;
    if (keys[SDL_SCANCODE_LCTRL] || keys[SDL_SCANCODE_RCTRL]) input |= 4096;
    SDL_MouseButtonFlags buttons = SDL_GetMouseState(NULL, NULL);
    if (buttons & SDL_BUTTON_LMASK) input |= 16;
    if (buttons & SDL_BUTTON_RMASK) input |= 16384;
    return input;
}

float lw_mouse_x(void) { return mouse_x; }
float lw_mouse_y(void) { return mouse_y; }

void lw_begin(float x, float y, float z, float yaw, float pitch, float aim, int theme) {
    static const float air[][3] = {
        {.055f,.084f,.11f}, {.06f,.13f,.16f}, {.16f,.10f,.07f}, {.07f,.165f,.135f}
    };
    const float *fog = air[theme];
    SDL_GetWindowSizeInPixels(window, &width, &height);
    glViewport(0, 0, width, height);
    glClearColor(fog[0], fog[1], fog[2], 1.0f);
    glUniform3fv(air_color, 1, fog);
    glUniform1f(surface_time, (float)(SDL_GetTicks() % 1000000) * .001f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    float sy = sinf(yaw), cy = cosf(yaw), sp = sinf(pitch), cp = cosf(pitch);
    glUniform3f(eye, x, y, z);
    glUniform1f(zoom, aim);
    glUniform3f(right_axis, cy, 0, sy);
    glUniform3f(up_axis, -sy * sp, cp, cy * sp);
    glUniform3f(look_axis, sy * cp, sp, -cy * cp);
    glUniform1f(aspect, (float)width / (float)(height > 0 ? height : 1));
}

void lw_box(float x, float y, float z, float w, float h, float d, int material) {
    static const float palette[][3] = {
        {.25f,.35f,.39f}, {.38f,.45f,.48f}, {.50f,.53f,.46f},
        {.81f,.45f,.14f}, {.79f,.22f,.15f}, {.22f,.82f,.68f},
        {.10f,.28f,.35f}, {.85f,.70f,.23f}, {.25f,.29f,.25f},
        {.34f,.51f,.56f}, {.55f,.37f,.26f}, {.29f,.47f,.39f}, {.82f,.38f,.17f}
    };
    glUniform3f(center, x, y, z);
    glUniform3f(size, w, h, d);
    glUniform3fv(color, 1, palette[material]);
    glUniform1i(surface_kind, material);
    glDrawArrays(GL_TRIANGLES, 0, 36);
}

void lw_begin_weapon(void) {
    glClear(GL_DEPTH_BUFFER_BIT);
    glUniform1i(view_model, 1);
}

void lw_end_weapon(void) { glUniform1i(view_model, 0); }

static void hud_flush(void) {
    glBufferData(GL_ARRAY_BUFFER, hud_vertex_count * sizeof(HudVertex),
                 hud_vertices, GL_STREAM_DRAW);
    glDrawArrays(GL_TRIANGLES, 0, (GLsizei)hud_vertex_count);
    hud_vertex_count = 0;
}

static void hud_rect(int x, int y, int w, int h, float r, float g, float b) {
    if (hud_vertex_count + 6 > sizeof hud_vertices / sizeof hud_vertices[0])
        hud_flush();
    const HudVertex bottom_left = {x, y, r, g, b};
    const HudVertex bottom_right = {x + w, y, r, g, b};
    const HudVertex top_left = {x, y + h, r, g, b};
    const HudVertex top_right = {x + w, y + h, r, g, b};
    hud_vertices[hud_vertex_count++] = bottom_left;
    hud_vertices[hud_vertex_count++] = bottom_right;
    hud_vertices[hud_vertex_count++] = top_left;
    hud_vertices[hud_vertex_count++] = top_left;
    hud_vertices[hud_vertex_count++] = bottom_right;
    hud_vertices[hud_vertex_count++] = top_right;
}

/* Five pixels wide, seven rows, most significant bit at the left edge. */
static const unsigned char glyphs[36][7] = {
    {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30},
    {14,17,16,16,16,17,14}, {30,17,17,17,17,17,30},
    {31,16,16,30,16,16,31}, {31,16,16,30,16,16,16},
    {14,17,16,23,17,17,15}, {17,17,17,31,17,17,17},
    {31,4,4,4,4,4,31},     {7,2,2,2,18,18,12},
    {17,18,20,24,20,18,17}, {16,16,16,16,16,16,31},
    {17,27,21,21,17,17,17}, {17,25,21,19,17,17,17},
    {14,17,17,17,17,17,14}, {30,17,17,30,16,16,16},
    {14,17,17,17,21,18,13}, {30,17,17,30,20,18,17},
    {15,16,16,14,1,1,30},   {31,4,4,4,4,4,4},
    {17,17,17,17,17,17,14}, {17,17,17,17,17,10,4},
    {17,17,17,21,21,27,17}, {17,17,10,4,10,17,17},
    {17,17,10,4,4,4,4},     {31,1,2,4,8,16,31},
    {14,17,19,21,25,17,14}, {4,12,4,4,4,4,14},
    {14,17,1,2,4,8,31},    {30,1,1,14,1,1,30},
    {2,6,10,18,31,2,2},    {31,16,16,30,1,1,30},
    {14,16,16,30,17,17,14}, {31,1,2,4,8,8,8},
    {14,17,17,14,17,17,14}, {14,17,17,15,1,1,14}
};

static int hud_text_scale(void) {
    if (height >= 960 && width >= 680) return 3;
    return width >= 400 ? 2 : 1;
}

static void hud_text(int x, int y, int scale, const char *text) {
    for (; *text; ++text, x += 6 * scale) {
        int index;
        if (*text >= 'A' && *text <= 'Z') index = *text - 'A';
        else if (*text >= '0' && *text <= '9') index = 26 + *text - '0';
        else continue;
        const unsigned char *glyph = glyphs[index];
        for (int row = 0; row < 7; ++row) {
            int col = 0;
            while (col < 5) {
                if (!(glyph[row] & (16 >> col))) {
                    ++col;
                    continue;
                }
                int start = col++;
                while (col < 5 && (glyph[row] & (16 >> col))) ++col;
                hud_rect(x + start * scale, y + (6 - row) * scale,
                         (col - start) * scale, scale, .92f, .96f, .98f);
            }
        }
    }
}

void lw_hud(int health, int feedback, const char *objective, const char *prompt,
            const char *weapon, int rounds, int reloading) {
    if (width <= 0 || height <= 0) return;
    glDisable(GL_DEPTH_TEST);
    glUseProgram(hud_program);
    glBindVertexArray(hud_vao);
    glBindBuffer(GL_ARRAY_BUFFER, hud_vbo);
    glUniform2f(hud_viewport, (float)width, (float)height);
    float red = feedback == 2 ? .22f : .93f;
    float green = feedback == 1 ? .55f : .93f;
    hud_rect(width / 2 - 6, height / 2, 13, 1, red, green, green);
    hud_rect(width / 2, height / 2 - 6, 1, 13, red, green, green);
    hud_rect(16, 16, 104, 9, .13f, .16f, .19f);
    if (health > 0) hud_rect(18, 18, health, 5, .3f, .85f, .65f);
    int scale = hud_text_scale();
    char weapon_label[48];
    if (reloading) snprintf(weapon_label, sizeof weapon_label, "%s  RELOADING", weapon);
    else snprintf(weapon_label, sizeof weapon_label, "%s  %02d", weapon, rounds);
    int weapon_w = (int)strlen(weapon_label) * 6 * scale;
    hud_rect(width - weapon_w - 24, 12, weapon_w + 12, 7 * scale + 10, .07f, .11f, .14f);
    hud_text(width - weapon_w - 18, 17, scale, weapon_label);
    int label_y = height - 20 - 7 * scale;
    int label_w = (int)strlen(objective) * 6 * scale;
    hud_rect(12, label_y - 5, label_w + 12, 7 * scale + 10, .07f, .11f, .14f);
    hud_rect(12, label_y - 5, 2, 7 * scale + 10, .22f, .82f, .68f);
    hud_text(18, label_y, scale, objective);
    if (*prompt) {
        int prompt_w = (int)strlen(prompt) * 6 * scale;
        int prompt_x = (width - prompt_w) / 2;
        int prompt_y = height / 2 - 24 - 7 * scale;
        hud_rect(prompt_x - 8, prompt_y - 5, prompt_w + 16, 7 * scale + 10, .07f, .11f, .14f);
        hud_text(prompt_x, prompt_y, scale, prompt);
    }
    hud_flush();
    glBindVertexArray(vao);
    glUseProgram(program);
    glEnable(GL_DEPTH_TEST);
}

int lw_hud_ok(void) {
    unsigned char pixel[4];
    int scale = hud_text_scale();
    /* Top-left pixel of the initial objective's D. */
    glReadPixels(18, height - 20 - scale, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, pixel);
    return glGetError() == GL_NO_ERROR && pixel[0] > 200 && pixel[1] > 200 && pixel[2] > 200;
}

int lw_scene_ok(void) {
    if (width <= 0 || height < 4) return 0;
    unsigned char floor_pixel[4], wall_pixel[4];
    glReadPixels(width / 2, height / 4, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, floor_pixel);
    glReadPixels(width / 2, 3 * height / 4, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, wall_pixel);
    return glGetError() == GL_NO_ERROR && floor_pixel[1] > 35 &&
           wall_pixel[0] > wall_pixel[2] + 40;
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
