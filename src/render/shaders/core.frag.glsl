#version 150
uniform sampler2D image;
uniform vec4 color;
uniform int recolor_count;
uniform vec3 recolor_from[8];
uniform vec4 recolor_to[8];
uniform float tolerance;
in vec2 frag_uv;
out vec4 fragment;
void main() {
    vec4 sampled = texture(image, frag_uv);
    if (recolor_count == 0) {
        fragment = sampled * color;
        return;
    }
    fragment = vec4(0.0);
    for (int i = 0; i < recolor_count; i++) {
        vec3 difference = abs(sampled.rgb - recolor_from[i]);
        if (max(max(difference.r, difference.g), difference.b) <= tolerance) {
            fragment = recolor_to[i];
            break;
        }
    }
}
