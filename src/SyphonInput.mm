#include "SyphonInput.hh"

#include <godot_cpp/classes/rd_texture_format.hpp>
#include <godot_cpp/classes/rd_texture_view.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>

#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <Syphon/Syphon.h>

using namespace godot;

// Shared GL objects for all SyphonInput instances.
// The GL context is passed to each SyphonOpenGLClient at init time.
namespace {
CGLContextObj g_input_gl_context = nullptr;
GLuint g_input_gl_target_tex = 0;
GLuint g_input_read_fbo = 0;
GLuint g_input_draw_fbo = 0;
} // namespace

void SyphonInput::_bind_methods() {

  ClassDB::bind_method(D_METHOD("get_server_name"),
                       &SyphonInput::get_server_name);
  ClassDB::bind_method(D_METHOD("set_server_name", "name"),
                       &SyphonInput::set_server_name);
  ClassDB::bind_method(D_METHOD("get_texture"), &SyphonInput::get_texture);
  ClassDB::bind_method(D_METHOD("set_texture", "texture"),
                       &SyphonInput::set_texture);

  ClassDB::add_property("SyphonInput", {Variant::STRING, "server_name"},
                        "set_server_name", "get_server_name");
  ClassDB::add_property(
      "SyphonInput",
      {Variant::OBJECT, "texture", PROPERTY_HINT_RESOURCE_TYPE, "Texture2DRD"},
      "set_texture", "get_texture");
}

SyphonInput::SyphonInput() {

  RenderingServer::get_singleton()->connect(
      "frame_pre_draw",
      callable_mp(this, &SyphonInput::_receive_texture));
}

SyphonInput::~SyphonInput() {

  RenderingServer::get_singleton()->disconnect(
      "frame_pre_draw",
      callable_mp(this, &SyphonInput::_receive_texture));

  _release_client();
  _release_texture();
}

String SyphonInput::get_server_name() const {
  return _server_name;
}

void SyphonInput::set_server_name(String p_name) {
  _server_name = p_name;
  _release_client();
}

Ref<Texture2DRD> SyphonInput::get_texture() const {
  return _texture;
}

void SyphonInput::set_texture(Ref<Texture2DRD> p_texture) {

  if (_texture == p_texture) {
    return;
  }

  if (_texture.is_valid()) {
    _texture->set_texture_rd_rid(RID());
  }

  _texture = p_texture;

  if (_texture.is_valid() && _rd_texture.is_valid()) {
    _texture->set_texture_rd_rid(_rd_texture);
  }
}

bool SyphonInput::_create_client() {

  _release_client();

  auto rs = RenderingServer::get_singleton();
  if (rs->get_current_rendering_driver_name() != "metal") {
    ERR_PRINT("SyphonInput: Only the Metal rendering driver is supported.");
    return false;
  }

  // Create the shared GL context and GL objects on first use.
  if (!g_input_gl_context) {

    CGLPixelFormatAttribute attrs[] = {
        kCGLPFAOpenGLProfile,
        (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
        (CGLPixelFormatAttribute)0};

    CGLPixelFormatObj pix;
    GLint npix;
    CGLChoosePixelFormat(attrs, &pix, &npix);

    if (!pix) {
      ERR_PRINT("SyphonInput: Failed to create pixel format");
      return false;
    }

    CGLCreateContext(pix, nullptr, &g_input_gl_context);
    CGLReleasePixelFormat(pix);

    if (!g_input_gl_context) {
      ERR_PRINT("SyphonInput: Failed to create GL context");
      return false;
    }

    CGLSetCurrentContext(g_input_gl_context);

    glGenTextures(1, &g_input_gl_target_tex);
    glGenFramebuffers(1, &g_input_read_fbo);
    glGenFramebuffers(1, &g_input_draw_fbo);
  }

  NSArray *servers = [[SyphonServerDirectory sharedDirectory] servers];
  NSDictionary *selected = nil;

  for (NSDictionary *server in servers) {

    NSString *name = server[SyphonServerDescriptionNameKey];

    if (_server_name.is_empty() ||
        [name isEqualToString:[NSString stringWithUTF8String:
                                            _server_name.utf8().get_data()]]) {
      selected = server;
      break;
    }
  }

  if (!selected) {
    return false;
  }

  SyphonOpenGLClient *client =
      [[SyphonOpenGLClient alloc] initWithServerDescription:selected
                                                    context:g_input_gl_context
                                                    options:nil
                                            newFrameHandler:nil];

  if (!client) {
    return false;
  }

  _client = (__bridge_retained void *)client;

  return true;
}

void SyphonInput::_release_client() {

  if (_client) {
    SyphonOpenGLClient *client =
        (__bridge_transfer SyphonOpenGLClient *)_client;
    [client stop];
    _client = nullptr;
  }
}

bool SyphonInput::_create_texture(uint32_t p_width, uint32_t p_height) {

  auto rd = RenderingServer::get_singleton()->get_rendering_device();

  if (!rd) {
    return false;
  }

  _release_texture();

  Ref<RDTextureFormat> fmt;
  fmt.instantiate();
  fmt->set_format(RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM);
  fmt->set_width(p_width);
  fmt->set_height(p_height);
  fmt->set_depth(1);
  fmt->set_array_layers(1);
  fmt->set_mipmaps(1);
  fmt->set_texture_type(RenderingDevice::TEXTURE_TYPE_2D);
  fmt->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
  fmt->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT |
                      RenderingDevice::TEXTURE_USAGE_CAN_UPDATE_BIT |
                      RenderingDevice::TEXTURE_USAGE_CAN_COPY_TO_BIT);

  Ref<RDTextureView> view;
  view.instantiate();

  _rd_texture = rd->texture_create(fmt, view);

  if (!_rd_texture.is_valid()) {
    return false;
  }

  _texture_width = p_width;
  _texture_height = p_height;

  if (_texture.is_valid()) {
    _texture->set_texture_rd_rid(_rd_texture);
  }

  return true;
}

void SyphonInput::_release_texture() {

  if (_rd_texture.is_valid()) {

    if (_texture.is_valid()) {
      _texture->set_texture_rd_rid(RID());
    }

    auto rd = RenderingServer::get_singleton()->get_rendering_device();

    if (rd) {
      rd->free_rid(_rd_texture);
    }

    _rd_texture = RID();
    _texture_width = 0;
    _texture_height = 0;
  }
}

void SyphonInput::_receive_texture() {

  if (_texture.is_null()) {
    return;
  }

  if (!_client) {
    if (!_create_client()) {
      return;
    }
  }

  SyphonOpenGLClient *client = (__bridge SyphonOpenGLClient *)_client;
  SyphonOpenGLImage *image = [client newFrameImage];

  if (!image) {
    return;
  }

  GLuint tex = image.textureName;
  uint32_t width = (uint32_t)image.textureSize.width;
  uint32_t height = (uint32_t)image.textureSize.height;

  // Recreate the RD texture if the resolution changed.
  if (!_rd_texture.is_valid() || _texture_width != width ||
      _texture_height != height) {
    if (!_create_texture(width, height)) {
      return;
    }
  }

  auto rd = RenderingServer::get_singleton()->get_rendering_device();

  void *native = reinterpret_cast<void *>(rd->get_driver_resource(
      RenderingDevice::DRIVER_RESOURCE_TEXTURE, _rd_texture, 0));

  if (!native) {
    return;
  }

  id<MTLTexture> metal_texture = (__bridge id<MTLTexture>)native;

  if (!metal_texture) {
    return;
  }

  IOSurfaceRef surface = nullptr;

  if ([metal_texture respondsToSelector:@selector(iosurface)]) {
    surface = metal_texture.iosurface;
  }

  if (!surface) {
    ERR_PRINT("SyphonInput: Target texture is not IOSurface-backed");
    return;
  }

  CGLSetCurrentContext(g_input_gl_context);

  // Bind the IOSurface-backed Metal texture to the shared GL target texture.
  glBindTexture(GL_TEXTURE_RECTANGLE, g_input_gl_target_tex);
  CGLTexImageIOSurface2D(g_input_gl_context, GL_TEXTURE_RECTANGLE, GL_RGBA,
                         (GLsizei)width, (GLsizei)height, GL_BGRA,
                         GL_UNSIGNED_INT_8_8_8_8_REV, surface, 0);

  // Blit from Syphon's GL texture into the IOSurface-backed target texture,
  // which simultaneously writes into the Metal texture backing the same surface.
  glBindFramebuffer(GL_READ_FRAMEBUFFER, g_input_read_fbo);
  glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                         GL_TEXTURE_RECTANGLE, tex, 0);

  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, g_input_draw_fbo);
  glFramebufferTexture2D(GL_DRAW_FRAMEBUFFER, GL_COLOR_ATTACHMENT0,
                         GL_TEXTURE_RECTANGLE, g_input_gl_target_tex, 0);

  glBlitFramebuffer(0, 0, (GLint)width, (GLint)height, 0, 0, (GLint)width,
                    (GLint)height, GL_COLOR_BUFFER_BIT, GL_NEAREST);

  glBindFramebuffer(GL_FRAMEBUFFER, 0);
}
