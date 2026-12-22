Fixed: `doctor`'s renderer and lighting checks now read scripts too (#481). SDFGI, SSIL, SSR, volumetric fog, VoxelGI, FogVolume, TAA or FSR turned on in GDScript or C#
  warns with its line when the project or an Android, iOS or Web preset does not draw it, and SSAO, glow, depth of field, FXAA and SMAA are noted. A script that asks for the
  renderer or the platform gets a note instead of a warning. CameraAttributes made in code no longer give the false white-screen warning.
