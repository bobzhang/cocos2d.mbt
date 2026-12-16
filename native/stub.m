// Native backend for cocos2d.mbt: a thin C layer over sokol_app (window,
// input, frame loop) and sokol_gfx (Metal), plus CoreText for system fonts
// and ImageIO for image files. All engine logic stays in MoonBit; this file
// only owns GPU objects and the platform loop.
//
// macOS only for now. The file is Objective-C (.m) because sokol_app.h
// must be compiled as Objective-C on Apple platforms.

#if defined(__APPLE__)

#define SOKOL_IMPL
#define SOKOL_METAL
#define SOKOL_NO_ENTRY
#include "sokol/sokol_log.h"
#include "sokol/sokol_app.h"
#include "sokol/sokol_gfx.h"
#include "sokol/sokol_glue.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <CoreText/CoreText.h>
#include <ImageIO/ImageIO.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include <moonbit.h>

// ---------------------------------------------------------------------------
// Callbacks into MoonBit. sokol's callbacks carry no user data, so the
// closures live here; each is called through a closed MoonBit trampoline
// (FuncRef) that takes the closure as its first argument. MoonBit functions
// take ownership of their arguments, so the closure is incref'd per call.

typedef void (*init_tramp_t)(void *closure);
typedef void (*frame_tramp_t)(void *closure, double dt);
typedef void (*event_tramp_t)(void *closure, int32_t kind, int32_t id, double x,
                              double y, int32_t key, int32_t extra);

static struct {
  init_tramp_t init_tramp;
  void *init_closure;
  frame_tramp_t frame_tramp;
  void *frame_closure;
  event_tramp_t event_tramp;
  void *event_closure;
} cb;

// ---------------------------------------------------------------------------
// GPU state.

#define MAX_TEXTURES 4096
#define MAX_STENCIL_DEPTH 32

typedef struct {
  sg_image image;
  sg_view view;
  int live;
} texture_slot;

static struct {
  int ready;
  sg_shader shader;
  sg_pipeline pipelines[4]; // by blend mode: normal, additive, multiply, opaque
  sg_pipeline stencil_write[MAX_STENCIL_DEPTH];
  sg_pipeline stencil_erase[MAX_STENCIL_DEPTH + 1];
  sg_pipeline stencil_test[MAX_STENCIL_DEPTH + 1][4];
  sg_sampler samplers[2];   // linear, nearest
  texture_slot white;
  texture_slot textures[MAX_TEXTURES];
  sg_buffer vbuf, ibuf;
  size_t vcap, icap; // capacities in bytes
  // CPU staging for interleaved vertices: x, y, u, v (float) + RGBA8.
  uint8_t *staging;
  size_t staging_cap;
  float view[12]; // mat3 as three padded float4 columns
  float fs_params[4]; // alpha_threshold + padding
  // Current draw state, to skip redundant applies.
  uint32_t cur_pip_id;
  int cur_slot, cur_filter;
  int stencil_mode, stencil_ref;
  float alpha_threshold, cur_alpha_threshold;
  int in_pass;
  int clip_empty; // the active clip has no area: skip draws
  int frame_ready; // this frame's vertex and index data were written
} gfx;

// Largest texture (and font atlas) side we create.
#define MAX_TEXTURE_SIDE 4096

static const char *shader_src =
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct params { float4 c0; float4 c1; float4 c2; };\n"
    "struct vs_in {\n"
    "  float2 pos [[attribute(0)]];\n"
    "  float2 uv [[attribute(1)]];\n"
    "  float4 color [[attribute(2)]];\n"
    "};\n"
    "struct vs_out { float4 pos [[position]]; float2 uv; float4 color; };\n"
    "vertex vs_out vs_main(vs_in in [[stage_in]], constant params& p "
    "[[buffer(0)]]) {\n"
    "  vs_out o;\n"
    "  float3 q = p.c0.xyz * in.pos.x + p.c1.xyz * in.pos.y + p.c2.xyz;\n"
    "  o.pos = float4(q.xy, 0.0, 1.0);\n"
    "  o.uv = in.uv;\n"
    "  o.color = in.color;\n"
    "  return o;\n"
    "}\n"
    "struct fs_params { float alpha_threshold; float _pad0; float _pad1; float _pad2; };\n"
    "fragment float4 fs_main(vs_out in [[stage_in]], constant fs_params& fp "
    "[[buffer(0)]], texture2d<float> tex [[texture(0)]], sampler smp "
    "[[sampler(0)]]) {\n"
    "  float4 c = tex.sample(smp, in.uv) * in.color;\n"
    "  if (fp.alpha_threshold > 0.0 && c.a < fp.alpha_threshold) {\n"
    "    discard_fragment();\n"
    "  }\n"
    "  return c;\n"
    "}\n";

static sg_pipeline make_pipeline(int blend, int stencil_mode, int stencil_ref) {
  sg_pipeline_desc pd = {0};
  pd.shader = gfx.shader;
  pd.layout.buffers[0].stride = 20;
  pd.layout.attrs[0].format = SG_VERTEXFORMAT_FLOAT2;
  pd.layout.attrs[0].offset = 0;
  pd.layout.attrs[1].format = SG_VERTEXFORMAT_FLOAT2;
  pd.layout.attrs[1].offset = 8;
  pd.layout.attrs[2].format = SG_VERTEXFORMAT_UBYTE4N;
  pd.layout.attrs[2].offset = 16;
  pd.index_type = SG_INDEXTYPE_UINT32;
  pd.primitive_type = SG_PRIMITIVETYPE_TRIANGLES;
  pd.cull_mode = SG_CULLMODE_NONE;
  pd.depth.pixel_format = SG_PIXELFORMAT_DEPTH_STENCIL;
  pd.depth.compare = SG_COMPAREFUNC_ALWAYS;
  pd.depth.write_enabled = false;
  if (stencil_mode == 1 || stencil_mode == 2) {
    // Stencil write/erase: color writes disabled, compare == ref, INCR or DECR.
    pd.colors[0].write_mask = SG_COLORMASK_NONE;
    pd.stencil.enabled = true;
    pd.stencil.read_mask = 0xFF;
    pd.stencil.write_mask = 0xFF;
    pd.stencil.ref = (uint8_t)stencil_ref;
    sg_stencil_op pass_op =
        stencil_mode == 1 ? SG_STENCILOP_INCR_CLAMP : SG_STENCILOP_DECR_CLAMP;
    pd.stencil.front.compare = SG_COMPAREFUNC_EQUAL;
    pd.stencil.front.fail_op = SG_STENCILOP_KEEP;
    pd.stencil.front.depth_fail_op = SG_STENCILOP_KEEP;
    pd.stencil.front.pass_op = pass_op;
    pd.stencil.back = pd.stencil.front;
  } else {
    sg_blend_state *b = &pd.colors[0].blend;
    // Premultiplied alpha throughout (see render/types.mbt `Blend`).
    switch (blend) {
    case 0: // normal
      b->enabled = true;
      b->src_factor_rgb = b->src_factor_alpha = SG_BLENDFACTOR_ONE;
      b->dst_factor_rgb = b->dst_factor_alpha =
          SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
      break;
    case 1: // additive
      b->enabled = true;
      b->src_factor_rgb = b->src_factor_alpha = SG_BLENDFACTOR_ONE;
      b->dst_factor_rgb = b->dst_factor_alpha = SG_BLENDFACTOR_ONE;
      break;
    case 2: // multiply
      b->enabled = true;
      // D3D11 rejects *_COLOR factors for alpha; DST_ALPHA is equivalent
      // there for premultiplied content.
      b->src_factor_rgb = SG_BLENDFACTOR_DST_COLOR;
      b->src_factor_alpha = SG_BLENDFACTOR_DST_ALPHA;
      b->dst_factor_rgb = b->dst_factor_alpha =
          SG_BLENDFACTOR_ONE_MINUS_SRC_ALPHA;
      break;
    default: // opaque
      b->enabled = false;
      break;
    }
    if (stencil_mode == 3) {
      pd.stencil.enabled = true;
      pd.stencil.read_mask = 0xFF;
      pd.stencil.write_mask = 0x00;
      pd.stencil.ref = (uint8_t)stencil_ref;
      pd.stencil.front.compare = SG_COMPAREFUNC_EQUAL;
      pd.stencil.front.fail_op = SG_STENCILOP_KEEP;
      pd.stencil.front.depth_fail_op = SG_STENCILOP_KEEP;
      pd.stencil.front.pass_op = SG_STENCILOP_KEEP;
      pd.stencil.back = pd.stencil.front;
    }
  }
  pd.label = "cocos2d-pipeline";
  return sg_make_pipeline(&pd);
}

static sg_pipeline get_pipeline(int blend, int stencil_mode, int stencil_ref) {
  if (stencil_mode == 0) {
    return gfx.pipelines[blend];
  }
  if (stencil_mode == 1) {
    int r = stencil_ref < 0 ? 0
            : (stencil_ref >= MAX_STENCIL_DEPTH ? MAX_STENCIL_DEPTH - 1 : stencil_ref);
    if (gfx.stencil_write[r].id == SG_INVALID_ID) {
      gfx.stencil_write[r] = make_pipeline(0, 1, r);
    }
    return gfx.stencil_write[r];
  }
  if (stencil_mode == 2) {
    int r = stencil_ref < 0 ? 0
            : (stencil_ref > MAX_STENCIL_DEPTH ? MAX_STENCIL_DEPTH : stencil_ref);
    if (gfx.stencil_erase[r].id == SG_INVALID_ID) {
      gfx.stencil_erase[r] = make_pipeline(0, 2, r);
    }
    return gfx.stencil_erase[r];
  }
  int r = stencil_ref < 0 ? 0
          : (stencil_ref > MAX_STENCIL_DEPTH ? MAX_STENCIL_DEPTH : stencil_ref);
  if (gfx.stencil_test[r][blend].id == SG_INVALID_ID) {
    gfx.stencil_test[r][blend] = make_pipeline(blend, 3, r);
  }
  return gfx.stencil_test[r][blend];
}

static void make_pipelines(void) {
  sg_shader_desc sd = {0};
  sd.vertex_func.source = shader_src;
  sd.vertex_func.entry = "vs_main";
  sd.fragment_func.source = shader_src;
  sd.fragment_func.entry = "fs_main";
  sd.uniform_blocks[0].stage = SG_SHADERSTAGE_VERTEX;
  sd.uniform_blocks[0].size = sizeof(gfx.view);
  sd.uniform_blocks[0].msl_buffer_n = 0;
  sd.uniform_blocks[1].stage = SG_SHADERSTAGE_FRAGMENT;
  sd.uniform_blocks[1].size = sizeof(gfx.fs_params);
  sd.uniform_blocks[1].msl_buffer_n = 0;
  sd.views[0].texture.stage = SG_SHADERSTAGE_FRAGMENT;
  sd.views[0].texture.image_type = SG_IMAGETYPE_2D;
  sd.views[0].texture.sample_type = SG_IMAGESAMPLETYPE_FLOAT;
  sd.views[0].texture.msl_texture_n = 0;
  sd.samplers[0].stage = SG_SHADERSTAGE_FRAGMENT;
  sd.samplers[0].sampler_type = SG_SAMPLERTYPE_FILTERING;
  sd.samplers[0].msl_sampler_n = 0;
  sd.texture_sampler_pairs[0].stage = SG_SHADERSTAGE_FRAGMENT;
  sd.texture_sampler_pairs[0].view_slot = 0;
  sd.texture_sampler_pairs[0].sampler_slot = 0;
  sd.label = "cocos2d-sprite";
  gfx.shader = sg_make_shader(&sd);

  for (int blend = 0; blend < 4; blend++) {
    gfx.pipelines[blend] = make_pipeline(blend, 0, 0);
  }
  // Pre-warm depth-1 stencil pipelines to avoid first-use hitches.
  gfx.stencil_write[0] = make_pipeline(0, 1, 0);
  gfx.stencil_erase[1] = make_pipeline(0, 2, 1);
  gfx.stencil_test[1][0] = make_pipeline(0, 3, 1);

  for (int f = 0; f < 2; f++) {
    sg_sampler_desc smp = {0};
    smp.min_filter = smp.mag_filter = f == 0 ? SG_FILTER_LINEAR : SG_FILTER_NEAREST;
    smp.wrap_u = smp.wrap_v = SG_WRAP_CLAMP_TO_EDGE;
    gfx.samplers[f] = sg_make_sampler(&smp);
  }
}

// Make an immutable RGBA8 texture. `rgba` holds straight (non-premultiplied)
// alpha; it is premultiplied here, as the web backend does at upload.
static texture_slot make_texture(int w, int h, const uint8_t *rgba) {
  texture_slot t = {0};
  size_t n = (size_t)w * (size_t)h * 4;
  uint8_t *px = (uint8_t *)malloc(n);
  if (!px)
    return t;
  for (size_t i = 0; i < n; i += 4) {
    uint32_t a = rgba[i + 3];
    px[i + 0] = (uint8_t)((rgba[i + 0] * a + 127) / 255);
    px[i + 1] = (uint8_t)((rgba[i + 1] * a + 127) / 255);
    px[i + 2] = (uint8_t)((rgba[i + 2] * a + 127) / 255);
    px[i + 3] = (uint8_t)a;
  }
  sg_image_desc id = {0};
  id.width = w;
  id.height = h;
  id.pixel_format = SG_PIXELFORMAT_RGBA8;
  id.data.ptr = px;
  id.data.size = n;
  t.image = sg_make_image(&id);
  free(px);
  if (sg_query_image_state(t.image) != SG_RESOURCESTATE_VALID) {
    sg_destroy_image(t.image);
    memset(&t, 0, sizeof t);
    return t;
  }
  sg_view_desc vd = {0};
  vd.texture.image = t.image;
  t.view = sg_make_view(&vd);
  if (sg_query_view_state(t.view) != SG_RESOURCESTATE_VALID) {
    sg_destroy_view(t.view);
    sg_destroy_image(t.image);
    memset(&t, 0, sizeof t);
    return t;
  }
  t.live = 1;
  return t;
}

static void free_texture(texture_slot *t) {
  if (t->live) {
    sg_destroy_view(t->view);
    sg_destroy_image(t->image);
  }
  memset(t, 0, sizeof(*t));
}

// ---------------------------------------------------------------------------
// sokol_app callbacks.

static void app_init(void) {
  sg_desc desc = {0};
  desc.environment = sglue_environment();
  // One image + one view per texture slot (sokol's defaults are 128/256).
  desc.image_pool_size = MAX_TEXTURES + 8;
  desc.view_pool_size = MAX_TEXTURES + 8;
  desc.pipeline_pool_size = 256;
  desc.logger.func = slog_func;
  sg_setup(&desc);
  make_pipelines();
  uint8_t white[4] = {255, 255, 255, 255};
  gfx.white = make_texture(1, 1, white);
  gfx.ready = 1;
  if (cb.init_tramp) {
    moonbit_incref(cb.init_closure);
    cb.init_tramp(cb.init_closure);
  }
}

static void app_frame(void) {
  if (cb.frame_tramp) {
    moonbit_incref(cb.frame_closure);
    cb.frame_tramp(cb.frame_closure, sapp_frame_duration());
  }
  if (gfx.in_pass) { // a frame was begun but not ended: end and present it
    sg_end_pass();
    sg_commit();
    gfx.in_pass = 0;
  }
}

static int mouse_down = 0;

static void app_cleanup(void) {
  for (int i = 0; i < MAX_TEXTURES; i++) {
    free_texture(&gfx.textures[i]);
  }
  sg_shutdown();
  free(gfx.staging);
  memset(&gfx, 0, sizeof gfx);
  // The MoonBit closures were owned for the app's lifetime: release them.
  if (cb.init_closure)
    moonbit_decref(cb.init_closure);
  if (cb.frame_closure)
    moonbit_decref(cb.frame_closure);
  if (cb.event_closure)
    moonbit_decref(cb.event_closure);
  memset(&cb, 0, sizeof cb);
  mouse_down = 0;
}

// Event kinds sent to MoonBit (see native/app.mbt).
enum {
  EV_DOWN = 0,
  EV_MOVE = 1,
  EV_UP = 2,
  EV_CANCEL = 3,
  EV_HOVER = 4,
  EV_WHEEL = 5,
  EV_KEY_DOWN = 6,
  EV_KEY_UP = 7,
  EV_BLUR = 8,
};

static void send_event(int32_t kind, int32_t id, double x, double y, int32_t key,
                 int32_t extra) {
  if (!cb.event_tramp)
    return;
  moonbit_incref(cb.event_closure);
  cb.event_tramp(cb.event_closure, kind, id, x, y, key, extra);
}

static void app_event(const sapp_event *e) {
  // Positions in window points (what the camera's viewport uses).
  double s = sapp_dpi_scale();
  double x = e->mouse_x / s, y = e->mouse_y / s;
  switch (e->type) {
  case SAPP_EVENTTYPE_MOUSE_DOWN:
    if (e->mouse_button == SAPP_MOUSEBUTTON_LEFT) {
      mouse_down = 1;
      send_event(EV_DOWN, 0, x, y, 0, 0);
    }
    break;
  case SAPP_EVENTTYPE_MOUSE_UP:
    if (e->mouse_button == SAPP_MOUSEBUTTON_LEFT && mouse_down) {
      mouse_down = 0;
      send_event(EV_UP, 0, x, y, 0, 0);
    }
    break;
  case SAPP_EVENTTYPE_MOUSE_MOVE:
    send_event(mouse_down ? EV_MOVE : EV_HOVER, 0, x, y, 0, 0);
    break;
  case SAPP_EVENTTYPE_MOUSE_SCROLL:
    // Match the browser's WheelEvent: positive = scroll down/right, in
    // roughly pixel-sized units; sent ×1000 as integers.
    send_event(EV_WHEEL, 0, x, y, (int32_t)(-e->scroll_x * 10.0 * 1000.0),
               (int32_t)(-e->scroll_y * 10.0 * 1000.0));
    break;
  case SAPP_EVENTTYPE_TOUCHES_BEGAN:
  case SAPP_EVENTTYPE_TOUCHES_MOVED:
  case SAPP_EVENTTYPE_TOUCHES_ENDED:
  case SAPP_EVENTTYPE_TOUCHES_CANCELLED:
    for (int i = 0; i < e->num_touches; i++) {
      const sapp_touchpoint *t = &e->touches[i];
      if (!t->changed)
        continue;
      int kind = e->type == SAPP_EVENTTYPE_TOUCHES_BEGAN   ? EV_DOWN
                 : e->type == SAPP_EVENTTYPE_TOUCHES_MOVED ? EV_MOVE
                 : e->type == SAPP_EVENTTYPE_TOUCHES_ENDED ? EV_UP
                                                           : EV_CANCEL;
      // Offset touch ids so they never collide with the mouse (id 0).
      send_event(kind, (int32_t)(t->identifier & 0x3fffffff) + 1, t->pos_x / s,
           t->pos_y / s, 0, 0);
    }
    break;
  case SAPP_EVENTTYPE_KEY_DOWN:
    send_event(EV_KEY_DOWN, 0, 0, 0, (int32_t)e->key_code, e->key_repeat ? 1 : 0);
    break;
  case SAPP_EVENTTYPE_KEY_UP:
    send_event(EV_KEY_UP, 0, 0, 0, (int32_t)e->key_code, 0);
    break;
  case SAPP_EVENTTYPE_UNFOCUSED:
  case SAPP_EVENTTYPE_SUSPENDED:
    if (mouse_down) {
      mouse_down = 0;
    }
    send_event(EV_BLUR, 0, 0, 0, 0, 0);
    break;
  default:
    break;
  }
}

// ---------------------------------------------------------------------------
// Exports.

MOONBIT_FFI_EXPORT void cc_run(int32_t width, int32_t height,
                               moonbit_bytes_t title, void *init_tramp,
                               void *init_closure, void *frame_tramp,
                               void *frame_closure, void *event_tramp,
                               void *event_closure) {
  if (cb.init_closure) // a second run replaces the first one's callbacks
    moonbit_decref(cb.init_closure);
  if (cb.frame_closure)
    moonbit_decref(cb.frame_closure);
  if (cb.event_closure)
    moonbit_decref(cb.event_closure);
  cb.init_tramp = (init_tramp_t)init_tramp;
  cb.init_closure = init_closure; // owned: kept for the app's lifetime
  cb.frame_tramp = (frame_tramp_t)frame_tramp;
  cb.frame_closure = frame_closure;
  cb.event_tramp = (event_tramp_t)event_tramp;
  cb.event_closure = event_closure;
  sapp_desc desc = {0};
  desc.init_cb = app_init;
  desc.frame_cb = app_frame;
  desc.cleanup_cb = app_cleanup;
  desc.event_cb = app_event;
  desc.width = width;
  desc.height = height;
  desc.high_dpi = true;
  desc.depth_format = SAPP_PIXELFORMAT_DEPTH_STENCIL;
  desc.window_title = (const char *)title; // borrowed: copied by sokol
  desc.logger.func = slog_func;
  sapp_run(&desc);
}

MOONBIT_FFI_EXPORT int32_t cc_ready(void) { return gfx.ready; }

MOONBIT_FFI_EXPORT double cc_width(void) {
  return gfx.ready ? sapp_widthf() / sapp_dpi_scale() : 0.0;
}

MOONBIT_FFI_EXPORT double cc_height(void) {
  return gfx.ready ? sapp_heightf() / sapp_dpi_scale() : 0.0;
}

MOONBIT_FFI_EXPORT int32_t cc_framebuffer_width(void) {
  return gfx.ready ? sapp_width() : 0;
}

MOONBIT_FFI_EXPORT int32_t cc_framebuffer_height(void) {
  return gfx.ready ? sapp_height() : 0;
}

MOONBIT_FFI_EXPORT void cc_quit(void) { sapp_request_quit(); }

MOONBIT_FFI_EXPORT int32_t cc_texture(int32_t slot, int32_t w, int32_t h,
                                      moonbit_bytes_t rgba) {
  uint64_t bytes = (uint64_t)(w > 0 ? w : 0) * (uint64_t)(h > 0 ? h : 0) * 4;
  if (!gfx.ready || slot < 0 || slot >= MAX_TEXTURES || w <= 0 || h <= 0 ||
      w > MAX_TEXTURE_SIDE || h > MAX_TEXTURE_SIDE ||
      bytes > (uint64_t)Moonbit_array_length(rgba)) {
    return 0;
  }
  free_texture(&gfx.textures[slot]);
  gfx.textures[slot] = make_texture(w, h, rgba);
  gfx.cur_slot = -2; // force a rebind
  return gfx.textures[slot].live;
}

MOONBIT_FFI_EXPORT void cc_delete_texture(int32_t slot) {
  if (gfx.ready && slot >= 0 && slot < MAX_TEXTURES) {
    free_texture(&gfx.textures[slot]);
    gfx.cur_slot = -2;
  }
}

static void ensure_buffer(sg_buffer *buf, size_t *cap, size_t need, int index) {
  if (need <= *cap && buf->id != SG_INVALID_ID)
    return;
  size_t size = *cap ? *cap : 64 * 1024;
  while (size < need)
    size *= 2;
  if (buf->id != SG_INVALID_ID)
    sg_destroy_buffer(*buf);
  sg_buffer_desc bd = {0};
  bd.size = size;
  bd.usage.vertex_buffer = !index;
  bd.usage.index_buffer = index;
  bd.usage.write_transient = true;
  *buf = sg_make_buffer(&bd);
  *cap = sg_query_buffer_state(*buf) == SG_RESOURCESTATE_VALID ? size : 0;
}

// Start a frame: upload this frame's vertices and indices, clear.
// `xyuv` has 4 floats per vertex, `colors` one packed RGBA8 per vertex.
MOONBIT_FFI_EXPORT void cc_begin(double r, double g, double b, double *view,
                                 float *xyuv, uint32_t *colors,
                                 int32_t *indices) {
  if (!gfx.ready)
    return;
  int32_t n = Moonbit_array_length(colors);
  int32_t m = Moonbit_array_length(indices);
  size_t vbytes = (size_t)n * 20, ibytes = (size_t)m * 4;
  gfx.frame_ready = 0;
  if (gfx.staging_cap < vbytes) {
    uint8_t *grown = (uint8_t *)realloc(gfx.staging, vbytes * 2);
    if (!grown)
      n = m = 0; // out of memory: draw nothing this frame
    else {
      gfx.staging = grown;
      gfx.staging_cap = vbytes * 2;
    }
  }
  for (int32_t i = 0; i < n; i++) {
    memcpy(gfx.staging + i * 20, xyuv + i * 4, 16);
    memcpy(gfx.staging + i * 20 + 16, colors + i, 4);
  }
  if (n > 0 && m > 0) {
    ensure_buffer(&gfx.vbuf, &gfx.vcap, vbytes, 0);
    ensure_buffer(&gfx.ibuf, &gfx.icap, ibytes, 1);
  }
  if (n > 0 && m > 0 && gfx.vcap && gfx.icap) {
    sg_write_buffer_transient(&(sg_write_buffer_desc){
        .src.data = {.ptr = gfx.staging, .size = vbytes},
        .dst.buffer = gfx.vbuf,
        .size = vbytes,
    });
    sg_write_buffer_transient(&(sg_write_buffer_desc){
        .src.data = {.ptr = indices, .size = ibytes},
        .dst.buffer = gfx.ibuf,
        .size = ibytes,
    });
    gfx.frame_ready = 1; // both transient buffers hold this frame's data
  }
  // The view matrix as three float4 columns.
  for (int c = 0; c < 3; c++) {
    for (int k = 0; k < 3; k++)
      gfx.view[c * 4 + k] = (float)view[c * 3 + k];
    gfx.view[c * 4 + 3] = 0.0f;
  }
  sg_pass pass = {0};
  pass.action.colors[0].load_action = SG_LOADACTION_CLEAR;
  pass.action.colors[0].clear_value = (sg_color){(float)r, (float)g, (float)b, 1.0f};
  pass.action.depth.load_action = SG_LOADACTION_DONTCARE;
  pass.action.stencil.load_action = SG_LOADACTION_CLEAR;
  pass.action.stencil.clear_value = 0;
  pass.swapchain = sglue_swapchain();
  sg_begin_pass(&pass);
  gfx.in_pass = 1;
  gfx.clip_empty = 0;
  gfx.cur_pip_id = SG_INVALID_ID;
  gfx.cur_slot = gfx.cur_filter = -1;
  gfx.stencil_mode = 0;
  gfx.stencil_ref = 0;
  gfx.alpha_threshold = 0.0f;
  gfx.cur_alpha_threshold = -1.0f;
}

MOONBIT_FFI_EXPORT void cc_scissor(int32_t on, int32_t x, int32_t y, int32_t w,
                                   int32_t h) {
  if (!gfx.in_pass)
    return;
  // sokol (like Metal) can't express an empty scissor — it would grow to
  // 1×1 px — so an empty clip skips drawing instead, matching WebGL.
  gfx.clip_empty = on && (w <= 0 || h <= 0);
  if (gfx.clip_empty)
    return;
  if (on)
    sg_apply_scissor_rect(x, y, w, h, false);
  else
    sg_apply_scissor_rect(0, 0, sapp_width(), sapp_height(), false);
}

MOONBIT_FFI_EXPORT void cc_stencil(int32_t mode, int32_t level,
                                   double alpha_threshold) {
  if (!gfx.in_pass)
    return;
  gfx.stencil_mode = (mode >= 0 && mode <= 3) ? mode : 0;
  gfx.stencil_ref = level < 0 ? 0
                    : (level > MAX_STENCIL_DEPTH ? MAX_STENCIL_DEPTH : level);
  gfx.alpha_threshold =
      (gfx.stencil_mode == 1 || gfx.stencil_mode == 2) ? (float)alpha_threshold
                                                       : 0.0f;
}

// `slot < 0` draws with a 1×1 white texture (vertex colors only).
MOONBIT_FFI_EXPORT void cc_draw(int32_t slot, int32_t blend, int32_t filter,
                                int32_t first, int32_t count) {
  if (!gfx.in_pass || !gfx.frame_ready || gfx.clip_empty || count <= 0)
    return;
  if (blend < 0 || blend > 3)
    blend = 0;
  if (filter < 0 || filter > 1)
    filter = 0;
  sg_pipeline pip = get_pipeline(blend, gfx.stencil_mode, gfx.stencil_ref);
  if (pip.id == SG_INVALID_ID)
    return;
  int rebind = 0;
  if (pip.id != gfx.cur_pip_id) {
    // Applying a pipeline resets bindings and uniforms.
    sg_apply_pipeline(pip);
    sg_apply_uniforms(0, &(sg_range){gfx.view, sizeof(gfx.view)});
    gfx.fs_params[0] = gfx.alpha_threshold;
    sg_apply_uniforms(1, &(sg_range){gfx.fs_params, sizeof(gfx.fs_params)});
    gfx.cur_pip_id = pip.id;
    gfx.cur_alpha_threshold = gfx.alpha_threshold;
    rebind = 1;
  } else if (gfx.alpha_threshold != gfx.cur_alpha_threshold) {
    gfx.fs_params[0] = gfx.alpha_threshold;
    sg_apply_uniforms(1, &(sg_range){gfx.fs_params, sizeof(gfx.fs_params)});
    gfx.cur_alpha_threshold = gfx.alpha_threshold;
  }
  int live = slot >= 0 && slot < MAX_TEXTURES && gfx.textures[slot].live;
  int key = live ? slot : -1;
  if (rebind || key != gfx.cur_slot || filter != gfx.cur_filter) {
    sg_bindings bind = {0};
    bind.vertex_buffers[0] = gfx.vbuf;
    bind.index_buffer = gfx.ibuf;
    bind.views[0] = live ? gfx.textures[slot].view : gfx.white.view;
    bind.samplers[0] = gfx.samplers[filter];
    sg_apply_bindings(&bind);
    gfx.cur_slot = key;
    gfx.cur_filter = filter;
  }
  sg_draw(first, count, 1);
}

MOONBIT_FFI_EXPORT void cc_end(void) {
  if (!gfx.in_pass)
    return;
  sg_end_pass();
  sg_commit();
  gfx.in_pass = 0;
}

// ---------------------------------------------------------------------------
// Files and images.

static moonbit_bytes_t empty_bytes(void) { return moonbit_make_bytes(0, 0); }

// Resolve a relative path: first against the working directory, then
// against the app bundle's Resources folder (a bundled app launched from
// Finder runs with "/" as its working directory). Returns a malloc'd path.
static char *resolve_path(const char *path) {
  struct stat st;
  if (path[0] == '/' || (stat(path, &st) == 0 && S_ISREG(st.st_mode))) {
    return strdup(path);
  }
  CFBundleRef bundle = CFBundleGetMainBundle();
  CFURLRef res = bundle ? CFBundleCopyResourcesDirectoryURL(bundle) : NULL;
  char dir[4096];
  if (res && CFURLGetFileSystemRepresentation(res, true, (UInt8 *)dir, sizeof dir)) {
    CFRelease(res);
    size_t n = strlen(dir) + strlen(path) + 2;
    char *full = (char *)malloc(n);
    snprintf(full, n, "%s/%s", dir, path);
    return full;
  }
  if (res)
    CFRelease(res);
  return strdup(path);
}

// Read a whole file. `ok[0]` is set to 1 on success.
MOONBIT_FFI_EXPORT moonbit_bytes_t cc_read_file(moonbit_bytes_t path,
                                                int32_t *ok) {
  ok[0] = 0;
  char *resolved = resolve_path((const char *)path);
  FILE *f = fopen(resolved, "rb");
  free(resolved);
  if (!f)
    return empty_bytes();
  fseek(f, 0, SEEK_END);
  long size = ftell(f);
  fseek(f, 0, SEEK_SET);
  if (size < 0 || size > 0x7fffffff) {
    fclose(f);
    return empty_bytes();
  }
  moonbit_bytes_t out = moonbit_make_bytes((int32_t)size, 0);
  size_t got = fread(out, 1, (size_t)size, f);
  fclose(f);
  if (got != (size_t)size) {
    moonbit_decref(out);
    return empty_bytes();
  }
  ok[0] = 1;
  return out;
}

// Decode an image file (PNG, JPEG, …) with ImageIO into straight-alpha
// RGBA8. `wh` receives width and height (0 on failure).
MOONBIT_FFI_EXPORT moonbit_bytes_t cc_load_image(moonbit_bytes_t path,
                                                 int32_t *wh) {
  wh[0] = wh[1] = 0;
  char *resolved = resolve_path((const char *)path);
  CFStringRef cfpath =
      CFStringCreateWithCString(NULL, resolved, kCFStringEncodingUTF8);
  free(resolved);
  if (!cfpath)
    return empty_bytes();
  CFURLRef url =
      CFURLCreateWithFileSystemPath(NULL, cfpath, kCFURLPOSIXPathStyle, false);
  CFRelease(cfpath);
  CGImageSourceRef src = url ? CGImageSourceCreateWithURL(url, NULL) : NULL;
  if (url)
    CFRelease(url);
  CGImageRef img = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
  if (src)
    CFRelease(src);
  if (!img)
    return empty_bytes();
  size_t iw = CGImageGetWidth(img), ih = CGImageGetHeight(img);
  if (iw == 0 || ih == 0 || iw > MAX_TEXTURE_SIDE || ih > MAX_TEXTURE_SIDE) {
    CGImageRelease(img);
    return empty_bytes();
  }
  int w = (int)iw, h = (int)ih;
  moonbit_bytes_t out = moonbit_make_bytes(w * h * 4, 0);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(
      out, w, h, 8, w * 4, cs,
      kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(cs);
  if (!ctx) {
    CGImageRelease(img);
    moonbit_decref(out);
    return empty_bytes();
  }
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
  CGContextRelease(ctx);
  CGImageRelease(img);
  // CoreGraphics gives premultiplied pixels; the engine wants straight.
  for (int i = 0; i < w * h * 4; i += 4) {
    uint8_t a = out[i + 3];
    if (a && a < 255) {
      for (int k = 0; k < 3; k++) {
        int v = (out[i + k] * 255 + a / 2) / a;
        out[i + k] = (uint8_t)(v > 255 ? 255 : v);
      }
    }
  }
  wh[0] = w;
  wh[1] = h;
  return out;
}

// ---------------------------------------------------------------------------
// System fonts with CoreText.

static CTFontRef font_from_family(const char *name, double px, int bold) {
  CTFontRef font = NULL;
  if (!strcmp(name, "system-ui") || !strcmp(name, "ui-rounded") ||
      !strcmp(name, "sans-serif") || !strcmp(name, "-apple-system")) {
    font = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, px, NULL);
  } else if (!strcmp(name, "serif") || !strcmp(name, "ui-serif")) {
    font = CTFontCreateWithName(CFSTR("Times New Roman"), px, NULL);
  } else if (!strcmp(name, "monospace") || !strcmp(name, "ui-monospace")) {
    font = CTFontCreateWithName(CFSTR("Menlo"), px, NULL);
  } else {
    CFStringRef s =
        CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    if (!s)
      return NULL;
    CTFontRef f = CTFontCreateWithName(s, px, NULL);
    // CoreText substitutes a default font for unknown names: accept only
    // a real match.
    CFStringRef got = f ? CTFontCopyFamilyName(f) : NULL;
    int match = got && CFStringCompare(got, s, kCFCompareCaseInsensitive) ==
                           kCFCompareEqualTo;
    CFStringRef full = f ? CTFontCopyFullName(f) : NULL;
    if (!match && full)
      match = CFStringCompare(full, s, kCFCompareCaseInsensitive) ==
              kCFCompareEqualTo;
    if (got)
      CFRelease(got);
    if (full)
      CFRelease(full);
    CFRelease(s);
    if (match)
      font = f;
    else if (f)
      CFRelease(f);
  }
  if (font && bold) {
    CTFontRef b =
        CTFontCreateCopyWithSymbolicTraits(font, px, NULL, kCTFontBoldTrait, kCTFontBoldTrait);
    if (b) {
      CFRelease(font);
      font = b;
    }
  }
  return font;
}

// Render `chars` (UTF-32 code points) from the first available family in
// `families` (NUL-separated names, tried in order) into an RGBA8 atlas
// (straight alpha). Characters the font lacks come from a system fallback
// font (as in the browser). `metrics` must hold 4 + 8 * len(chars) doubles;
// it receives [line_height, base, page_w, page_h] and per glyph [code, x, y,
// w, h, x_offset, y_offset, advance], as the web backend produces. If the
// atlas would be too large, page_w = page_h = 0 and no pixels are returned:
// the caller retries smaller.
MOONBIT_FFI_EXPORT moonbit_bytes_t cc_system_font(moonbit_bytes_t families,
                                                  double px, int32_t bold,
                                                  int32_t *chars,
                                                  double *metrics) {
  int32_t count = Moonbit_array_length(chars);
  int32_t flen = Moonbit_array_length(families);
  CTFontRef font = NULL;
  for (int32_t i = 0; i < flen && !font;) {
    const char *name = (const char *)families + i;
    size_t len = strnlen(name, (size_t)(flen - i));
    if (len)
      font = font_from_family(name, px, bold);
    i += (int32_t)len + 1;
  }
  if (!font)
    font = font_from_family("system-ui", px, bold);
  // Same line metrics as the browser backend: ascent + descent.
  double ascent = ceil(CTFontGetAscent(font));
  double descent = ceil(CTFontGetDescent(font));
  double line_height = ascent + descent;
  const int bleed = 1, pad = 3, max_w = 2048;
  size_t k = (size_t)count + 1;
  CGGlyph *glyphs = (CGGlyph *)calloc(k, sizeof(CGGlyph));
  CTFontRef *fonts = (CTFontRef *)calloc(k, sizeof(CTFontRef)); // per glyph
  CGRect *boxes = (CGRect *)calloc(k, sizeof(CGRect));
  CGSize *advances = (CGSize *)calloc(k, sizeof(CGSize));
  int *gx = (int *)calloc(k, sizeof(int));
  int *gy = (int *)calloc(k, sizeof(int));
  int *gw = (int *)calloc(k, sizeof(int));
  int *gh = (int *)calloc(k, sizeof(int));
  int x = pad, y = pad, row_h = 0, page_w = 0;
  for (int32_t i = 0; i < count; i++) {
    UniChar u[2];
    int32_t c = chars[i];
    int n = 1;
    if (c > 0xFFFF) {
      c -= 0x10000;
      u[0] = (UniChar)(0xD800 + (c >> 10));
      u[1] = (UniChar)(0xDC00 + (c & 0x3FF));
      n = 2;
    } else {
      u[0] = (UniChar)c;
    }
    CGGlyph g2[2] = {0, 0};
    CTFontRef f = (CTFontRef)CFRetain(font);
    if (!CTFontGetGlyphsForCharacters(f, u, g2, n)) {
      // Not in this font: ask CoreText which system font has it.
      CFStringRef str = CFStringCreateWithCharacters(NULL, u, n);
      CTFontRef alt = str ? CTFontCreateForString(font, str, CFRangeMake(0, n)) : NULL;
      if (str)
        CFRelease(str);
      if (alt) {
        CFRelease(f);
        f = alt;
        CTFontGetGlyphsForCharacters(f, u, g2, n);
      }
    }
    fonts[i] = f;
    glyphs[i] = g2[0];
    CTFontGetBoundingRectsForGlyphs(f, kCTFontOrientationHorizontal, &glyphs[i],
                                    &boxes[i], 1);
    CTFontGetAdvancesForGlyphs(f, kCTFontOrientationHorizontal, &glyphs[i],
                               &advances[i], 1);
    CGRect r = boxes[i];
    int w = r.size.width > 0 ? (int)ceil(r.size.width) + 2 * bleed + 1 : 0;
    int h = r.size.height > 0 ? (int)ceil(r.size.height) + 2 * bleed + 1 : 0;
    if (x + w + pad > max_w) {
      x = pad;
      y += row_h + pad;
      row_h = 0;
    }
    gx[i] = x;
    gy[i] = y;
    gw[i] = w;
    gh[i] = h;
    x += w + pad;
    if (h > row_h)
      row_h = h;
    if (x > page_w)
      page_w = x;
  }
  int page_h = y + row_h + pad;
  if (page_w < 1)
    page_w = 1;
  moonbit_bytes_t out = NULL;
  CGContextRef ctx = NULL;
  if (page_h <= MAX_TEXTURE_SIDE) {
    out = moonbit_make_bytes(page_w * page_h * 4, 0);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    ctx = CGBitmapContextCreate(
        out, page_w, page_h, 8, page_w * 4, cs,
        kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
  }
  if (ctx) {
    // White glyphs into a premultiplied bitmap (CoreGraphics is y up).
    CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
    CGContextSetAllowsFontSmoothing(ctx, false);
    for (int32_t i = 0; i < count; i++) {
      if (gw[i] == 0 || gh[i] == 0)
        continue;
      CGRect r = boxes[i];
      // Pen position so the glyph's box lands `bleed` px inside its cell.
      CGPoint pen = CGPointMake(gx[i] + bleed - floor(r.origin.x),
                                page_h - (gy[i] + bleed) - ceil(r.origin.y + r.size.height));
      CTFontDrawGlyphs(fonts[i], &glyphs[i], &pen, 1, ctx);
    }
    CGContextRelease(ctx);
    // White text: straight alpha is (255, 255, 255, a).
    for (int i = 0; i < page_w * page_h * 4; i += 4) {
      if (out[i + 3]) {
        out[i] = out[i + 1] = out[i + 2] = 255;
      }
    }
    metrics[2] = page_w;
    metrics[3] = page_h;
  } else {
    if (out)
      moonbit_decref(out);
    out = empty_bytes();
    metrics[2] = metrics[3] = 0; // too large: retry at a lower resolution
  }
  metrics[0] = line_height;
  metrics[1] = ascent;
  for (int32_t i = 0; i < count; i++) {
    CGRect r = boxes[i];
    double *m = metrics + 4 + i * 8;
    m[0] = chars[i];
    m[1] = gx[i];
    m[2] = gy[i];
    m[3] = gw[i];
    m[4] = gh[i];
    m[5] = floor(r.origin.x) - bleed;
    m[6] = ascent - ceil(r.origin.y + r.size.height) - bleed;
    m[7] = advances[i].width;
    if (fonts[i])
      CFRelease(fonts[i]);
  }
  free(glyphs);
  free(fonts);
  free(boxes);
  free(advances);
  free(gx);
  free(gy);
  free(gw);
  free(gh);
  CFRelease(font);
  return out;
}

#endif // __APPLE__
