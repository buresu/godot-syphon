#include "syphon_input.hh"

#include <godot_cpp/classes/rd_texture_format.hpp>
#include <godot_cpp/classes/rd_texture_view.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <Syphon/Syphon.h>
#include <simd/simd.h>

using namespace godot;

namespace {
enum {
  SYPHON_VERTEX_INPUT_INDEX_VERTICES = 0,
  SYPHON_VERTEX_INPUT_INDEX_VIEWPORT_SIZE = 1,
  SYPHON_TEXTURE_INDEX_ZERO = 0,
};

struct SyphonTextureVertex {
  vector_float2 position;
  vector_float2 texture_coordinate;
};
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

  if (_pipeline_state) {
    CFRelease(_pipeline_state);
    _pipeline_state = nullptr;
  }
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

  auto rd = rs->get_rendering_device();
  if (!rd) {
    return false;
  }

  id<MTLDevice> device = (__bridge id<MTLDevice>)reinterpret_cast<void *>(
      rd->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_LOGICAL_DEVICE,
                              RID(), 0));
  if (!device) {
    ERR_PRINT("SyphonInput: Failed to get Metal device");
    return false;
  }

  if (!_pipeline_state) {
    NSError *error = nil;
    NSBundle *bundle = [NSBundle bundleForClass:[SyphonMetalClient class]];
    id<MTLLibrary> library = [device newDefaultLibraryWithBundle:bundle
                                                           error:&error];
    if (!library) {
      const char *description =
          error ? error.localizedDescription.UTF8String : "unknown error";
      ERR_PRINT(String("SyphonInput: Failed to load Metal library: ") +
                String(description));
      return false;
    }

    MTLRenderPipelineDescriptor *descriptor =
        [MTLRenderPipelineDescriptor new];
    descriptor.label = @"SyphonInput Flip Pipeline";
    descriptor.vertexFunction =
        [library newFunctionWithName:@"textureToScreenVertexShader"];
    descriptor.fragmentFunction =
        [library newFunctionWithName:@"textureToScreenSamplingShader"];
    descriptor.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;

    id<MTLRenderPipelineState> pipeline =
        [device newRenderPipelineStateWithDescriptor:descriptor error:&error];
    if (!pipeline) {
      const char *description =
          error ? error.localizedDescription.UTF8String : "unknown error";
      ERR_PRINT(String("SyphonInput: Failed to create Metal pipeline: ") +
                String(description));
      return false;
    }

    _pipeline_state = (void *)CFBridgingRetain(pipeline);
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

  SyphonMetalClient *client =
      [[SyphonMetalClient alloc] initWithServerDescription:selected
                                                    device:device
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
    SyphonMetalClient *client = (__bridge_transfer SyphonMetalClient *)_client;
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
  fmt->set_format(RenderingDevice::DATA_FORMAT_B8G8R8A8_UNORM);
  fmt->set_width(p_width);
  fmt->set_height(p_height);
  fmt->set_depth(1);
  fmt->set_array_layers(1);
  fmt->set_mipmaps(1);
  fmt->set_texture_type(RenderingDevice::TEXTURE_TYPE_2D);
  fmt->set_samples(RenderingDevice::TEXTURE_SAMPLES_1);
  fmt->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT |
                      RenderingDevice::TEXTURE_USAGE_COLOR_ATTACHMENT_BIT |
                      RenderingDevice::TEXTURE_USAGE_CAN_UPDATE_BIT |
                      RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT |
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

  SyphonMetalClient *client = (__bridge SyphonMetalClient *)_client;
  id<MTLTexture> source_texture = [client newFrameImage];

  if (!source_texture) {
    return;
  }

  uint32_t width = (uint32_t)source_texture.width;
  uint32_t height = (uint32_t)source_texture.height;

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

  id<MTLTexture> target_texture = (__bridge id<MTLTexture>)native;

  if (!target_texture) {
    return;
  }

  id<MTLCommandQueue> command_queue =
      (__bridge id<MTLCommandQueue>)reinterpret_cast<void *>(
          rd->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_COMMAND_QUEUE,
                                  RID(), 0));
  if (!command_queue) {
    ERR_PRINT("SyphonInput: Failed to get Metal command queue");
    return;
  }

  id<MTLCommandBuffer> command_buffer = [command_queue commandBuffer];
  if (!command_buffer) {
    ERR_PRINT("SyphonInput: Failed to create Metal command buffer");
    return;
  }

  id<MTLRenderPipelineState> pipeline =
      (__bridge id<MTLRenderPipelineState>)_pipeline_state;
  if (!pipeline) {
    return;
  }

  const float half_width = (float)width / 2.0f;
  const float half_height = (float)height / 2.0f;
  const SyphonTextureVertex quad_vertices[] = {
      {{half_width, half_height}, {1.0f, 1.0f}},
      {{-half_width, half_height}, {0.0f, 1.0f}},
      {{-half_width, -half_height}, {0.0f, 0.0f}},
      {{half_width, half_height}, {1.0f, 1.0f}},
      {{-half_width, -half_height}, {0.0f, 0.0f}},
      {{half_width, -half_height}, {1.0f, 0.0f}},
  };
  vector_uint2 viewport_size = simd_make_uint2(width, height);

  MTLRenderPassDescriptor *render_pass =
      [MTLRenderPassDescriptor renderPassDescriptor];
  render_pass.colorAttachments[0].texture = target_texture;
  render_pass.colorAttachments[0].loadAction = MTLLoadActionClear;
  render_pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0);
  render_pass.colorAttachments[0].storeAction = MTLStoreActionStore;

  id<MTLRenderCommandEncoder> render_encoder =
      [command_buffer renderCommandEncoderWithDescriptor:render_pass];
  [render_encoder setViewport:(MTLViewport){0, 0, (double)width,
                                            (double)height, -1.0, 1.0}];
  [render_encoder setRenderPipelineState:pipeline];
  [render_encoder setVertexBytes:quad_vertices
                          length:sizeof(quad_vertices)
                         atIndex:SYPHON_VERTEX_INPUT_INDEX_VERTICES];
  [render_encoder setVertexBytes:&viewport_size
                          length:sizeof(viewport_size)
                         atIndex:SYPHON_VERTEX_INPUT_INDEX_VIEWPORT_SIZE];
  [render_encoder setFragmentTexture:source_texture
                              atIndex:SYPHON_TEXTURE_INDEX_ZERO];
  [render_encoder drawPrimitives:MTLPrimitiveTypeTriangle
                     vertexStart:0
                     vertexCount:6];
  [render_encoder endEncoding];

  [command_buffer commit];
  [command_buffer waitUntilCompleted];
}
