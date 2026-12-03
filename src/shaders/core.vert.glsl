#version 150
in vec2 pos;
in vec2 uv;
uniform vec2 size;
out vec2 f_uv;
void main() {
    gl_Position = vec4(pos.x / size.x * 2.0 - 1.0, 1.0 - pos.y / size.y * 2.0, 0.0, 1.0);
    f_uv = uv;
}
