#pragma once

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/texture2d.hpp>

namespace godot {

class SyphonOutput : public Node {
    GDCLASS(SyphonOutput, Node)

public:
    SyphonOutput();
    virtual ~SyphonOutput();

    String get_server_name() const;
    void set_server_name(String p_name);

    Ref<Texture2D> get_texture() const;
    void set_texture(Ref<Texture2D> p_texture);

protected:
    static void _bind_methods();

    bool _create_server();
    void _release_server();

    void _publish_texture();

private:
    // Syphon
    void *_server = nullptr;

    // Properties
    String _server_name = "godot-syphon";
    Ref<Texture2D> _texture;
};

} // namespace godot
