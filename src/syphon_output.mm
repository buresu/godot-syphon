#include "syphon_output.hh"

#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>

#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <Syphon/Syphon.h>

using namespace godot;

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

  auto rd = rs->get_rendering_device();
  if (!rd) {
    return false;
  }

  id<MTLDevice> device = (__bridge id<MTLDevice>)reinterpret_cast<void *>(
      rd->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_LOGICAL_DEVICE,
                              RID(), 0));

  if (!device) {
    ERR_PRINT("SyphonOutput: Failed to get Metal device");
    return false;
  }

  NSString *name =
      [NSString stringWithUTF8String:_server_name.utf8().get_data()];

  SyphonMetalServer *server =
      [[SyphonMetalServer alloc] initWithName:name device:device options:nil];

  if (!server) {
    ERR_PRINT("SyphonOutput: Failed to create SyphonMetalServer");
    return false;
  }

  _server = (__bridge_retained void *)server;

  return true;
}

void SyphonOutput::_release_server() {

  if (_server) {
    SyphonMetalServer *server = (__bridge_transfer SyphonMetalServer *)_server;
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

  id<MTLCommandQueue> command_queue =
      (__bridge id<MTLCommandQueue>)reinterpret_cast<void *>(
          rd->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_COMMAND_QUEUE,
                                  RID(), 0));
  if (!command_queue) {
    ERR_PRINT("SyphonOutput: Failed to get Metal command queue");
    return;
  }

  id<MTLCommandBuffer> command_buffer = [command_queue commandBuffer];
  if (!command_buffer) {
    ERR_PRINT("SyphonOutput: Failed to create Metal command buffer");
    return;
  }

  SyphonMetalServer *server = (__bridge SyphonMetalServer *)_server;

  [server publishFrameTexture:metal_texture
              onCommandBuffer:command_buffer
                  imageRegion:NSMakeRect(0, 0, metal_texture.width,
                                         metal_texture.height)
                      flipped:YES];
  [command_buffer commit];
}
