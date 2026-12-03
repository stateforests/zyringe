#version 150
uniform sampler2D tex;
uniform vec4 color;
uniform int key_count;
uniform vec3 key_match[8];
uniform vec4 key_color[8];
uniform float tolerance;
in vec2 f_uv;
out vec4 frag;
void main() {
    vec4 c = texture(tex, f_uv);
    if (key_count == 0) {
        frag = c * color;
        return;
    }
    frag = vec4(0.0);
    for (int i = 0; i < key_count; i++) {
        vec3 d = abs(c.rgb - key_match[i]);
        if (max(max(d.r, d.g), d.b) <= tolerance) {
            frag = key_color[i];
            break;
        }
    }
}
