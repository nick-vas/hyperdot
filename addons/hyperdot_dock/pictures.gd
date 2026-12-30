@tool
extends RefCounted
## Pictures on their way to and from Claude, as the base64 blocks its messages carry.

## The API takes no larger side when a chat holds many pictures.
const MAX_SIDE := 2000
const TYPES := {"png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp"}
## Read here and sent as PNG.
const CONVERTED := ["bmp", "tga", "svg"]


static func is_picture(path: String) -> bool:
	var extension := path.get_extension().to_lower()
	return TYPES.has(extension) or CONVERTED.has(extension)


## The picture in a file as an API image block, or an empty dictionary when it cannot be read.
static func block_from_file(path: String) -> Dictionary:
	var image := Image.load_from_file(path)
	if image == null or image.is_empty():
		return {}
	var type: String = TYPES.get(path.get_extension().to_lower(), "")
	if type == "" or _is_too_large(image):
		return block_from_image(image)
	return _block(type, FileAccess.get_file_as_bytes(path))


static func block_from_image(image: Image) -> Dictionary:
	if _is_too_large(image):
		var factor := float(MAX_SIDE) / maxi(image.get_width(), image.get_height())
		image.resize(maxi(1, int(image.get_width() * factor)), maxi(1, int(image.get_height() * factor)), Image.INTERPOLATE_LANCZOS)
	return _block("image/png", image.save_png_to_buffer())


## The picture in an API image block, or null when it is no kind Godot reads (a GIF, a link).
static func image_from_block(block: Dictionary) -> Image:
	var source: Dictionary = block.get("source", {})
	var bytes := Marshalls.base64_to_raw(str(source.get("data", "")))
	var image := Image.new()
	var error := ERR_FILE_UNRECOGNIZED
	match str(source.get("media_type", "")):
		"image/png":
			error = image.load_png_from_buffer(bytes)
		"image/jpeg":
			error = image.load_jpg_from_buffer(bytes)
		"image/webp":
			error = image.load_webp_from_buffer(bytes)
	return image if error == OK else null


## A copy no wider than `width` and no higher than `height`; small pictures keep their size.
static func thumbnail(image: Image, width: int, height: int) -> ImageTexture:
	var factor := minf(1.0, minf(float(width) / image.get_width(), float(height) / image.get_height()))
	var small: Image = image.duplicate()
	if factor < 1.0:
		small.resize(maxi(1, int(image.get_width() * factor)), maxi(1, int(image.get_height() * factor)), Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(small)


static func _is_too_large(image: Image) -> bool:
	return maxi(image.get_width(), image.get_height()) > MAX_SIDE


static func _block(type: String, bytes: PackedByteArray) -> Dictionary:
	return {"type": "image", "source": {"type": "base64", "media_type": type, "data": Marshalls.raw_to_base64(bytes)}}
