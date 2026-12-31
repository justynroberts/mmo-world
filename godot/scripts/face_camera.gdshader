shader_type canvas_item;
// What the camera sees, as a looking glass shows it (left and right changed over), cut to the shape of the frame
// from the middle of the picture. A camera gives its picture whole, or as light and colour apart (`kind`).
uniform sampler2D whole : source_color, filter_linear;
uniform sampler2D light : filter_linear;
uniform sampler2D colour : filter_linear;
uniform int kind = 1;              // CameraFeed's datatype: 1 whole, 2 and 3 light and colour apart
uniform vec2 part = vec2(1.0);     // how much of the camera's picture, each way, the frame shows
uniform bool glass = true;

void fragment() {
	vec2 at = (UV - 0.5) * part + 0.5;
	if (glass) {
		at.x = 1.0 - at.x;
	}
	if (kind == 1) {
		COLOR = vec4(texture(whole, at).rgb, 1.0);
	} else {
		vec3 c = vec3(texture(light, at).r, texture(colour, at).rg - vec2(0.5));
		c = mat3(vec3(1.0, 1.0, 1.0), vec3(0.0, -0.18732, 1.8556), vec3(1.57481, -0.46813, 0.0)) * c;
		// (Made for the screen as it is: what is drawn here is not darkened again.)
		COLOR = vec4(clamp(c, 0.0, 1.0), 1.0);
	}
}
