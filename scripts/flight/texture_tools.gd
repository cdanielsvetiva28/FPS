class_name TextureTools
extends RefCounted
## Loads textures with mipmaps for use from code.
##
## Godot adds mipmaps to a texture when the editor sees it used in 3D. It never
## sees textures that scripts load, so those shimmer in the distance unless we
## build the mipmaps ourselves.


static func mipmapped(path: String) -> ImageTexture:
	return ImageTexture.create_from_image(_image(path))


## All images must be the same size.
static func mipmapped_array(paths: Array[String]) -> Texture2DArray:
	var images: Array[Image] = []
	for path in paths:
		images.append(_image(path))
	var result := Texture2DArray.new()
	result.create_from_images(images)
	return result


static func _image(path: String) -> Image:
	var image := (load(path) as Texture2D).get_image()
	if image.is_compressed():
		image.decompress()
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	image.generate_mipmaps()
	return image
