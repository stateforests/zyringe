#version 120
attribute vec2 pos;
attribute vec2 uv;
uniform vec2 size;
varying vec2 f_uv;
void main() {
    gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0);
    f_uv = uv;
}
