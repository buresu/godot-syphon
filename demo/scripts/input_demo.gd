extends Control

@onready var syphon_input: SyphonInput = $SyphonInput
@onready var texture_rect: TextureRect = $TextureRect
@onready var label: Label = $Label

func _ready() -> void:
	texture_rect.texture = syphon_input.texture

func _process(_delta: float) -> void:
	var tex := syphon_input.texture
	if tex and tex.get_width() > 0:
		var server := syphon_input.server_name
		label.text = "Receiving: %s (%dx%d)" % [
			server if not server.is_empty() else "auto",
			tex.get_width(),
			tex.get_height()
		]
	else:
		label.text = "Waiting for sender..."
