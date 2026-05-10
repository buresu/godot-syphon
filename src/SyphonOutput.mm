#include "SyphonOutput.hh"

#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>
#import <Syphon/Syphon.h>

using namespace godot;

// Shared GL context and texture for all SyphonOutput instances.
// Created once on first use and kept alive for the process lifetime.
namespace {
CGLContextObj g_output_gl_context = nullptr;
GLuint g_output_gl_tex = 0;
} // namespace

void SyphonOutput::_bind_methods() {

  ClassDB::bind_method(D_METHOD("get_server_name"),
                       &SyphonOutput::get_server_name);
  ClassDB::bind_method(D_METHOD("set_server_name", "name"),
                       &SyphonOutput::set_server_name);
  ClassDB::bind_method(D_METHOD("get_texture"), &SyphonOutput::get_texture);
  ClassDB::bind_method(D_METHOD("set_texture", "texture"),
                       &SyphonOutput::set_texture);

  ClassDB::add_property("SyphonOutput", {Variant::STRING, "server_name"},
                        "set_server_name", "get_server_name");
  ClassDB::add_property(
      "SyphonOutput",
      {Variant::OBJECT, "texture", PROPERTY_HINT_RESOURCE_TYPE, "Texture2D"},
      "set_texture", "get_texture");
}

SyphonOutput::SyphonOutput() {

  RenderingServer::get_singleton()->connect(
      "frame_post_draw",
      callable_mp(this, &SyphonOutput::_publish_texture));
}

SyphonOutput::~SyphonOutput() {

  RenderingServer::get_singleton()->disconnect(
      "frame_post_draw",
      callable_mp(this, &SyphonOutput::_publish_texture));

  _release_server();
}

String SyphonOutput::get_server_name() const {
  return _server_name;
}

void SyphonOutput::set_server_name(String p_name) {
  _server_name = p_name;
  _release_server();
}

Ref<Texture2D> SyphonOutput::get_texture() const {
  return _texture;
}

void SyphonOutput::set_texture(Ref<Texture2D> p_texture) {
  _texture = p_texture;
}

bool SyphonOutput::_create_server() {

  _release_server();

  auto rs = RenderingServer::get_singleton();
  if (rs->get_current_rendering_driver_name() != "metal") {
    ERR_PRINT("SyphonOutput: Only the Metal rendering driver is supported.");
    return false;
  }

  // Create the shared GL context on first use.
  if (!g_output_gl_context) {

    CGLPixelFormatAttribute attrs[] = {
        kCGLPFAOpenGLProfile,
        (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
        (CGLPixelFormatAttribute)0};

    CGLPixelFormatObj pix;
    GLint npix;
    CGLChoosePixelFormat(attrs, &pix, &npix);

    if (!pix) {
      ERR_PRINT("SyphonOutput: Failed to create pixel format");
      return false;
    }

    CGLCreateContext(pix, nullptr, &g_output_gl_context);
    CGLReleasePixelFormat(pix);

    if (!g_output_gl_context) {
      ERR_PRINT("SyphonOutput: Failed to create GL context");
      return false;
    }

    CGLSetCurrentContext(g_output_gl_context);

    glGenTextures(1, &g_output_gl_tex);
    glBindTexture(GL_TEXTURE_RECTANGLE, g_output_gl_tex);
    glTexParameteri(GL_TEXTURE_RECTANGLE, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
    glTexParameteri(GL_TEXTURE_RECTANGLE, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
  }

  CGLSetCurrentContext(g_output_gl_context);

  NSString *name =
      [NSString stringWithUTF8String:_server_name.utf8().get_data()];

  SyphonOpenGLServer *server = [[SyphonOpenGLServer alloc]
      initWithName:name
           context:g_output_gl_context
           options:nil];

  if (!server) {
    ERR_PRINT("SyphonOutput: Failed to create SyphonOpenGLServer");
    return false;
  }

  _server = (__bridge_retained void *)server;

  return true;
}

void SyphonOutput::_release_server() {

  if (_server) {
    SyphonOpenGLServer *server =
        (__bridge_transfer SyphonOpenGLServer *)_server;
    [server stop];
    _server = nullptr;
  }
}

void SyphonOutput::_publish_texture() {

  if (_texture.is_null()) {
    return;
  }

  if (!_server) {
    if (!_create_server()) {
      return;
    }
  }

  auto rs = RenderingServer::get_singleton();
  auto rd = rs->get_rendering_device();

  if (!rd) {
    return;
  }

  RID rd_tex_rid = rs->texture_get_rd_texture(_texture->get_rid(), false);

  if (!rd_tex_rid.is_valid()) {
    return;
  }

  void *native = reinterpret_cast<void *>(rd->get_driver_resource(
      RenderingDevice::DRIVER_RESOURCE_TEXTURE, rd_tex_rid, 0));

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
    ERR_PRINT("SyphonOutput: Texture is not IOSurface-backed");
    return;
  }

  size_t width = IOSurfaceGetWidth(surface);
  size_t height = IOSurfaceGetHeight(surface);

  CGLSetCurrentContext(g_output_gl_context);

  glBindTexture(GL_TEXTURE_RECTANGLE, g_output_gl_tex);

  CGLError err = CGLTexImageIOSurface2D(
      g_output_gl_context, GL_TEXTURE_RECTANGLE, GL_RGBA, (GLsizei)width,
      (GLsizei)height, GL_BGRA, GL_UNSIGNED_INT_8_8_8_8_REV, surface, 0);

  if (err != kCGLNoError) {
    ERR_PRINT(String("SyphonOutput: CGLTexImageIOSurface2D failed: ") +
              String(CGLErrorString(err)));
    return;
  }

  SyphonOpenGLServer *server = (__bridge SyphonOpenGLServer *)_server;

  [server publishFrameTexture:g_output_gl_tex
               textureTarget:GL_TEXTURE_RECTANGLE
                 imageRegion:NSMakeRect(0, 0, width, height)
           textureDimensions:NSMakeSize(width, height)
                     flipped:NO];
}
