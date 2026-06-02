#pragma once

#include <godot_cpp/classes/texture2drd.hpp>

namespace godot {

// A Texture2DRD that self-manages a Syphon receive connection.
// Assign this resource directly to a TextureRect (or similar) and it will
// automatically pull frames from the named Syphon server each frame.
class SyphonTexture : public Texture2DRD {
  GDCLASS(SyphonTexture, Texture2DRD)

public:
  SyphonTexture();
  virtual ~SyphonTexture();

  String get_server_name() const;
  void set_server_name(String p_name);

protected:
  static void _bind_methods();

  bool _create_client();
  void _release_client();

  bool _create_texture(uint32_t p_width, uint32_t p_height);
  void _release_texture();

  void _receive_texture();

private:
  void *_client = nullptr;
  void *_pipeline_state = nullptr;

  RID _rd_texture;
  uint32_t _texture_width = 0;
  uint32_t _texture_height = 0;

  String _server_name;
};

} // namespace godot
