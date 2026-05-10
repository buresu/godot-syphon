extends Control

@onready var texture_rect: TextureRect = $TextureRect
@onready var label: Label = $Label

func _process(_delta: float) -> void:
	var tex := texture_rect.texture as SyphonTexture
	if tex and tex.get_width() > 0:
		label.text = "Receiving: %s (%dx%d)" % [
			tex.server_name if not tex.server_name.is_empty() else "auto",
			tex.get_width(),
			tex.get_height()
		]
	else:
		label.text = "Waiting for sender..."
