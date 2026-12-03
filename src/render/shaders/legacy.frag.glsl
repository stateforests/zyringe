#version 120
uniform sampler2D tex;
uniform vec4 color;
uniform int key_count;
uniform vec3 key_match[8];
uniform vec4 key_color[8];
uniform float tolerance;
varying vec2 f_uv;
void main() {
    vec4 c = texture2D(tex, f_uv);
    if (key_count == 0) {
        gl_FragColor = c * color;
        return;
    }
    gl_FragColor = vec4(0.0);
    for (int i = 0; i < 8; i++) {
        if (i >= key_count) break;
        vec3 d = abs(c.rgb - key_match[i]);
        if (max(max(d.r, d.g), d.b) <= tolerance) {
            gl_FragColor = key_color[i];
            break;
        }
    }
}
