// One wind for the whole game (#411), shared by foliage, water, particles and clouds. wind.gd (an autoload) and Wind.cs
// set the two global uniforms every frame and compute the same velocity on the CPU: change the formula in all three, or
// the grass and the leaves blown by physics part ways.
//
// Declare the globals in project.godot (Project Settings > Shader Globals), or let wind.gd add them before any scene
// loads: a shader that names a global nobody declared fails to compile.
//   wind       vec4: x, y the direction it blows toward on the ground (world x, z; unit length), z its steady speed and
//              w the gusts' extra speed, both in metres a second
//   wind_time  float: seconds, from the CPU (TIME wraps at an hour and the CPU cannot read it)
global uniform vec4 wind;
global uniform float wind_time;

// Gusts are waves this many metres long that travel downwind at the wind's speed, bent a little across it so a field
// does not sway in straight rows.
const float WIND_GUST_LENGTH = 24.0;

// How much of the gusts' speed blows at a world position now: 0 to 1.
float wind_gust(vec3 world_pos) {
	vec2 dir = wind.xy;
	float along = dot(world_pos.xz, dir);
	float across = dot(world_pos.xz, vec2(-dir.y, dir.x));
	float phase = (along - wind_time * max(wind.z, 1.0)) * (6.2831853 / WIND_GUST_LENGTH) + 0.8 * sin(across * 0.13);
	return 0.5 + 0.5 * sin(phase);
}

// The wind's velocity at a world position, in metres a second (horizontal).
vec3 wind_at(vec3 world_pos) {
	float speed = wind.z + wind.w * wind_gust(world_pos);
	return vec3(wind.x, 0.0, wind.y) * speed;
}
