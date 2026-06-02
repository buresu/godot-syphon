#pragma once

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/texture2drd.hpp>

namespace godot {

class SyphonInput : public Node {
    GDCLASS(SyphonInput, Node)

public:
    SyphonInput();
    virtual ~SyphonInput();

    String get_server_name() const;
    void set_server_name(String p_name);

    Ref<Texture2DRD> get_texture() const;
    void set_texture(Ref<Texture2DRD> p_texture);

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
    Ref<Texture2DRD> _texture;
};

} // namespace godot
