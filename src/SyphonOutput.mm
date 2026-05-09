#include "SyphonOutput.hh"

#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>

#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>

#import <OpenGL/OpenGL.h>
#import <OpenGL/gl3.h>

#import <Syphon/Syphon.h>

using namespace godot;

void SyphonOutput::_bind_methods() {

    ClassDB::bind_method(
        D_METHOD("_publish_texture"),
        &SyphonOutput::_publish_texture);

    ClassDB::bind_method(
        D_METHOD("get_server_name"),
        &SyphonOutput::get_server_name);

    ClassDB::bind_method(
        D_METHOD("set_server_name", "name"),
        &SyphonOutput::set_server_name);

    ClassDB::bind_method(
        D_METHOD("get_texture"),
        &SyphonOutput::get_texture);

    ClassDB::bind_method(
        D_METHOD("set_texture", "texture"),
        &SyphonOutput::set_texture);

    ClassDB::add_property(
        "SyphonOutput",
        {Variant::STRING, "server_name"},
        "set_server_name",
        "get_server_name");

    ClassDB::add_property(
        "SyphonOutput",
        {Variant::OBJECT, "texture", PROPERTY_HINT_RESOURCE_TYPE, "Texture2D"},
        "set_texture",
        "get_texture");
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

    NSString *name =
        [NSString stringWithUTF8String:_server_name.utf8().get_data()];

    _server = [[SyphonOpenGLServer alloc]
        initWithName:name
              context:CGLGetCurrentContext()
              options:nil];

    return _server != nil;
}

void SyphonOutput::_release_server() {

    if (_server) {
      SyphonOpenGLServer *server =
        (__bridge SyphonOpenGLServer *)_server;
        [server stop];
        [server release];
        _server = nil;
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

    RID rd_tex_rid =
        rs->texture_get_rd_texture(_texture->get_rid(), false);

    if (!rd_tex_rid.is_valid()) {
        return;
    }

    void *native =
        reinterpret_cast<void *>(rd->get_driver_resource(
            RenderingDevice::DRIVER_RESOURCE_TEXTURE,
            rd_tex_rid,
            0));

    if (!native) {
        return;
    }

    id<MTLTexture> metal_texture =
        (__bridge id<MTLTexture>)native;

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

    static CGLContextObj gl_context = nullptr;
    static GLuint gl_tex = 0;

    if (!gl_context) {

        CGLPixelFormatAttribute attrs[] = {
            kCGLPFAOpenGLProfile,
            (CGLPixelFormatAttribute)kCGLOGLPVersion_3_2_Core,
            (CGLPixelFormatAttribute)0
        };

        CGLPixelFormatObj pix;
        GLint npix;

        CGLChoosePixelFormat(attrs, &pix, &npix);

        if (!pix) {
            ERR_PRINT("SyphonOutput: Failed to create pixel format");
            return;
        }

        CGLCreateContext(pix, nullptr, &gl_context);

        CGLReleasePixelFormat(pix);

        if (!gl_context) {
            ERR_PRINT("SyphonOutput: Failed to create GL context");
            return;
        }

        CGLSetCurrentContext(gl_context);

        glGenTextures(1, &gl_tex);

        glBindTexture(GL_TEXTURE_RECTANGLE, gl_tex);

        glTexParameteri(
            GL_TEXTURE_RECTANGLE,
            GL_TEXTURE_MIN_FILTER,
            GL_LINEAR);

        glTexParameteri(
            GL_TEXTURE_RECTANGLE,
            GL_TEXTURE_MAG_FILTER,
            GL_LINEAR);
    }

    CGLSetCurrentContext(gl_context);

    glBindTexture(GL_TEXTURE_RECTANGLE, gl_tex);

    size_t width = IOSurfaceGetWidth(surface);
    size_t height = IOSurfaceGetHeight(surface);

    CGLError err =
        CGLTexImageIOSurface2D(
            gl_context,
            GL_TEXTURE_RECTANGLE,
            GL_RGBA,
            (GLsizei)width,
            (GLsizei)height,
            GL_BGRA,
            GL_UNSIGNED_INT_8_8_8_8_REV,
            surface,
            0);

    if (err != kCGLNoError) {

        ERR_PRINT(
            String("SyphonOutput: CGLTexImageIOSurface2D failed: ")
            + String(CGLErrorString(err)));

        return;
    }

    NSRect region =
        NSMakeRect(0, 0, width, height);

    SyphonOpenGLServer *server =
      (__bridge SyphonOpenGLServer *)_server;

    [server publishFrameTexture:
        gl_tex
                 textureTarget:GL_TEXTURE_RECTANGLE
                   imageRegion:region
             textureDimensions:NSMakeSize(width, height)
                        flipped:NO];
}
