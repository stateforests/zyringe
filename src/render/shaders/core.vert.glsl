#version 150
in vec2 position;
in vec2 uv;
uniform vec2 size;
out vec2 frag_uv;
void main() {
    gl_Position = vec4(position.x / size.x * 2.0 - 1.0, 1.0 - position.y / size.y * 2.0, 0.0, 1.0);
    frag_uv = uv;
}
