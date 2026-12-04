#version 120
uniform sampler2D image;
uniform vec4 color;
uniform int recolor_count;
uniform vec3 recolor_from[8];
uniform vec4 recolor_to[8];
uniform float tolerance;
varying vec2 frag_uv;
void main() {
    vec4 sampled = texture2D(image, frag_uv);
    if (recolor_count == 0) {
        gl_FragColor = sampled * color;
        return;
    }
    gl_FragColor = vec4(0.0);
    for (int i = 0; i < 8; i++) {
        if (i >= recolor_count) break;
        vec3 difference = abs(sampled.rgb - recolor_from[i]);
        if (max(max(difference.r, difference.g), difference.b) <= tolerance) {
            gl_FragColor = recolor_to[i];
            break;
        }
    }
}
