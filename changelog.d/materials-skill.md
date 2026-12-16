Added: the `materials` skill (physically based albedo, metallic and roughness values, what StandardMaterial3D does
before a shader is needed, import settings per texture slot, renderers and decals, and seven shader recipes drawn and
timed under Compatibility), and the `art` runner's `material` and `albedo` rules: a texture whose feature flag is off, a
normal map imported or placed as colour (or a height map as a normal map), a 3D texture without mipmaps, metallic between
0 and 1, and albedo darker or brighter than real surfaces (#409).
