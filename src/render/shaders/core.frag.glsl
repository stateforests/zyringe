#version 150
uniform sampler2D tex;
uniform vec4 color;
uniform int recolor_count;
uniform vec3 recolor_from[8];
uniform vec4 recolor_to[8];
uniform float tolerance;
in vec2 f_uv;
out vec4 frag;
void main() {
    vec4 c = texture(tex, f_uv);
    if (recolor_count == 0) {
        frag = c * color;
        return;
    }
    frag = vec4(0.0);
    for (int i = 0; i < recolor_count; i++) {
        vec3 d = abs(c.rgb - recolor_from[i]);
        if (max(max(d.r, d.g), d.b) <= tolerance) {
            frag = recolor_to[i];
            break;
        }
    }
}
