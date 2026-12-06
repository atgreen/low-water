#define GL_GLEXT_PROTOTYPES
#include <SDL3/SDL.h>
#include <GL/gl.h>
#include <math.h>
#include <stdio.h>

static SDL_Window *window;
static SDL_GLContext context;
static SDL_AudioStream *audio;
static GLuint program, vao;
static GLint eye, right_axis, up_axis, look_axis, aspect, center, size, color;
static int width, height;
static float mouse_x, mouse_y;
static unsigned int window_events;

static const char *vertex_source =
    "#version 330 core\n"
    "uniform vec3 eye, rightAxis, upAxis, lookAxis, center, size;\n"
    "uniform float aspect;\n"
    "out float shade; out vec3 world;\n"
    "const vec3 p[8] = vec3[8](vec3(-1,-1,-1),vec3(1,-1,-1),"
    "vec3(1,1,-1),vec3(-1,1,-1),vec3(-1,-1,1),vec3(1,-1,1),"
    "vec3(1,1,1),vec3(-1,1,1));\n"
    "const int corners[36] = int[36](0,1,2,0,2,3,4,7,6,4,6,5,"
    "0,3,7,0,7,4,1,5,6,1,6,2,0,4,5,0,5,1,3,2,6,3,6,7);\n"
    "const float light[6] = float[6](.62,.80,.59,.72,.44,1.0);\n"
    "void main() {\n"
    "  world = center + p[corners[gl_VertexID]] * size * .5;\n"
    "  vec3 point = world - eye;\n"
    "  float depth = dot(point,lookAxis);\n"
    "  gl_Position = vec4(dot(point,rightAxis)*1.43/aspect,"
    "      dot(point,upAxis)*1.43, 1.002*depth-.1001, depth);\n"
    "  shade = light[gl_VertexID / 6];\n"
    "}\n";

static const char *fragment_source =
    "#version 330 core\n"
    "uniform vec3 color;\n"
    "in float shade; in vec3 world; out vec4 pixel;\n"
    "void main() {\n"
    "  vec3 edge = step(vec3(.96),fract(world));\n"
    "  float grid = max(edge.x,max(edge.y,edge.z));\n"
    "  pixel = vec4(color * shade * (1.0 - .19 * grid), 1.0);\n"
    "}\n";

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

static int setup_renderer(void) {
    GLuint vertex = compile_shader(GL_VERTEX_SHADER, vertex_source);
    GLuint fragment = compile_shader(GL_FRAGMENT_SHADER, fragment_source);
    if (!vertex || !fragment) {
        glDeleteShader(vertex);
        glDeleteShader(fragment);
        return 0;
    }
    program = glCreateProgram();
    glAttachShader(program, vertex);
    glAttachShader(program, fragment);
    glLinkProgram(program);
    glDeleteShader(vertex);
    glDeleteShader(fragment);
    GLint ready;
    glGetProgramiv(program, GL_LINK_STATUS, &ready);
    if (!ready) {
        char log[2048];
        glGetProgramInfoLog(program, sizeof log, NULL, log);
        fprintf(stderr, "Low Water renderer: %s\n", log);
        return 0;
    }

    eye = glGetUniformLocation(program, "eye");
    right_axis = glGetUniformLocation(program, "rightAxis");
    up_axis = glGetUniformLocation(program, "upAxis");
    look_axis = glGetUniformLocation(program, "lookAxis");
    aspect = glGetUniformLocation(program, "aspect");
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
        glDeleteVertexArrays(1, &vao);
        glDeleteProgram(program);
        SDL_GL_DestroyContext(context);
    }
    if (window) SDL_DestroyWindow(window);
    audio = NULL;
    context = NULL;
    window = NULL;
    vao = program = 0;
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
            if (event.key.scancode == SDL_SCANCODE_ESCAPE) input |= 128;
        }
    }
    const bool *keys = SDL_GetKeyboardState(NULL);
    if (keys[SDL_SCANCODE_W]) input |= 1;
    if (keys[SDL_SCANCODE_S]) input |= 2;
    if (keys[SDL_SCANCODE_D]) input |= 4;
    if (keys[SDL_SCANCODE_A]) input |= 8;
    if (SDL_GetMouseState(NULL, NULL) & SDL_BUTTON_LMASK) input |= 16;
    return input;
}

float lw_mouse_x(void) { return mouse_x; }
float lw_mouse_y(void) { return mouse_y; }

void lw_title(const char *title) { SDL_SetWindowTitle(window, title); }

void lw_begin(float x, float z, float yaw, float pitch) {
    SDL_GetWindowSizeInPixels(window, &width, &height);
    glViewport(0, 0, width, height);
    glClearColor(.07f, .10f, .14f, 1.0f);
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    float sy = sinf(yaw), cy = cosf(yaw), sp = sinf(pitch), cp = cosf(pitch);
    glUniform3f(eye, x, 1.45f, z);
    glUniform3f(right_axis, cy, 0, sy);
    glUniform3f(up_axis, -sy * sp, cp, cy * sp);
    glUniform3f(look_axis, sy * cp, sp, -cy * cp);
    glUniform1f(aspect, (float)width / (float)(height > 0 ? height : 1));
}

void lw_box(float x, float y, float z, float w, float h, float d, int material) {
    static const float palette[][3] = {
        {.25f,.35f,.39f}, {.38f,.45f,.48f}, {.50f,.53f,.46f},
        {.81f,.45f,.14f}, {.79f,.22f,.15f}, {.22f,.82f,.68f},
        {.10f,.28f,.35f}, {.85f,.70f,.23f}, {.25f,.29f,.25f}
    };
    glUniform3f(center, x, y, z);
    glUniform3f(size, w, h, d);
    glUniform3fv(color, 1, palette[material]);
    glDrawArrays(GL_TRIANGLES, 0, 36);
}

static void hud_rect(int x, int y, int w, int h, float r, float g, float b) {
    glScissor(x, y, w, h);
    glClearColor(r, g, b, 1);
    glClear(GL_COLOR_BUFFER_BIT);
}

void lw_hud(int health, int flash) {
    glEnable(GL_SCISSOR_TEST);
    float white = flash ? .55f : .93f;
    hud_rect(width / 2 - 6, height / 2, 13, 1, .93f, white, white);
    hud_rect(width / 2, height / 2 - 6, 1, 13, .93f, white, white);
    hud_rect(16, 16, 104, 9, .13f, .16f, .19f);
    if (health > 0) hud_rect(18, 18, health, 5, .3f, .85f, .65f);
    glDisable(GL_SCISSOR_TEST);
}

int lw_scene_ok(void) {
    if (width <= 0 || height < 4) return 0;
    unsigned char floor_pixel[4], wall_pixel[4];
    glReadPixels(width / 2, height / 4, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, floor_pixel);
    glReadPixels(width / 2, 3 * height / 4, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, wall_pixel);
    return glGetError() == GL_NO_ERROR && floor_pixel[1] > 35 &&
           wall_pixel[0] > wall_pixel[2] + 40;
}

int lw_present(void) { return SDL_GL_SwapWindow(window); }
unsigned long long lw_ticks_ns(void) { return SDL_GetTicksNS(); }
void lw_delay_ns(unsigned long long delay) { SDL_DelayPrecise(delay); }
int lw_audio_queued(void) { return audio ? SDL_GetAudioStreamQueued(audio) : -1; }
int lw_audio_push(const float *pcm, int bytes) {
    return audio && SDL_PutAudioStreamData(audio, pcm, bytes) &&
           SDL_ResumeAudioStreamDevice(audio);
}
