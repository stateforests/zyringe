const std = @import("std");
const hooks = @import("hooks.zig");
const input = @import("input.zig");
const log = std.log.scoped(.clipboard);

const ATOM_ATOM = 4;
const ATOM_STRING = 31;
const WINDOW_CLASS_INPUT_ONLY = 2;
const PROP_MODE_REPLACE = 0;
const SELECTION_REQUEST = 30;
const SELECTION_NOTIFY = 31;

// loaded at runtime like luajit, so a missing one only disables the clipboard
const library_name = "libxcb.so.1";

const SetClipboardStringFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) void;

const Connection = opaque {};
const Window = u32;
const Atom = u32;
const Cookie = extern struct { sequence: c_uint };

const Screen = extern struct { root: Window };
const ScreenIterator = extern struct { data: *Screen, remaining: c_int, index: c_int };

const InternAtomReply = extern struct { response_type: u8, pad: u8, sequence: u16, length: u32, atom: Atom };

const GenericEvent = extern struct { response_type: u8, pad: u8, sequence: u16, rest: [29]u8 };

const SelectionRequest = extern struct {
    response_type: u8,
    pad: u8,
    sequence: u16,
    time: u32,
    owner: Window,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
};

const SelectionNotify = extern struct {
    response_type: u8 = SELECTION_NOTIFY,
    pad: u8 = 0,
    sequence: u16 = 0,
    time: u32,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
    tail: [12]u8 = @splat(0),
};

// c functions without their xcb_ prefix
const xcb = struct {
    pub var connect: *const fn (?[*:0]const u8, ?*c_int) callconv(.c) *Connection = undefined;
    pub var connection_has_error: *const fn (*Connection) callconv(.c) c_int = undefined;
    pub var disconnect: *const fn (*Connection) callconv(.c) void = undefined;
    pub var flush: *const fn (*Connection) callconv(.c) c_int = undefined;
    pub var generate_id: *const fn (*Connection) callconv(.c) u32 = undefined;
    pub var get_setup: *const fn (*Connection) callconv(.c) *const anyopaque = undefined;
    pub var setup_roots_iterator: *const fn (*const anyopaque) callconv(.c) ScreenIterator = undefined;
    pub var create_window: *const fn (*Connection, u8, Window, Window, i16, i16, u16, u16, u16, u16, u32, u32, ?*const anyopaque) callconv(.c) Cookie = undefined;
    pub var intern_atom: *const fn (*Connection, u8, u16, [*]const u8) callconv(.c) Cookie = undefined;
    pub var intern_atom_reply: *const fn (*Connection, Cookie, ?*anyopaque) callconv(.c) ?*InternAtomReply = undefined;
    pub var set_selection_owner: *const fn (*Connection, Window, Atom, u32) callconv(.c) Cookie = undefined;
    pub var change_property: *const fn (*Connection, u8, Window, Atom, Atom, u8, u32, *const anyopaque) callconv(.c) Cookie = undefined;
    pub var send_event: *const fn (*Connection, u8, Window, u32, *const anyopaque) callconv(.c) Cookie = undefined;
    pub var wait_for_event: *const fn (*Connection) callconv(.c) ?*GenericEvent = undefined;
};

pub var real_set_clipboard_string: ?SetClipboardStringFn = null;

var state: enum { off, ready, failed } = .off;
var connection: *Connection = undefined;
var window: Window = 0;
var atoms: struct { clipboard: Atom, targets: Atom, utf8: Atom } = undefined;

// the text is written by the game's thread and read by the serving one
var lock = std.atomic.Value(bool).init(false);
var text_buffer: [1024]u8 = undefined;
var text_length: usize = 0;

// ninjabrain bot reads the x11 clipboard, so f3+c is handed to xwayland too
pub fn setClipboardString(glfw_window: ?*anyopaque, text: [*:0]const u8) callconv(.c) void {
    if (real_set_clipboard_string) |real| real(glfw_window, text);
    const copied = std.mem.span(text);
    if (!std.mem.startsWith(u8, copied, "/execute in ")) return;
    if (state == .off) state = if (start()) .ready else .failed;
    if (state != .ready) return;

    acquire();
    text_length = @min(copied.len, text_buffer.len);
    @memcpy(text_buffer[0..text_length], copied[0..text_length]);
    release();

    _ = xcb.set_selection_owner(connection, window, atoms.clipboard, 0);
    _ = xcb.flush(connection);
}

fn acquire() void {
    while (lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
}

fn release() void {
    lock.store(false, .release);
}

fn start() bool {
    // x11 and xwayland already push to the needed endpoints
    if (input.backend() != .wayland) {
        log.info("not needed, glfw isn't on wayland", .{});
        return false;
    }
    hooks.loadLibrary(xcb, library_name, "xcb_") catch |err| {
        log.err("disabled, {s}", .{@errorName(err)});
        return false;
    };
    connection = connect() orelse {
        log.err("disabled, can't reach xwayland", .{});
        return false;
    };
    atoms = .{
        .clipboard = internAtom("CLIPBOARD") orelse return false,
        .targets = internAtom("TARGETS") orelse return false,
        .utf8 = internAtom("UTF8_STRING") orelse return false,
    };
    // selections need a window to own them
    window = xcb.generate_id(connection);
    _ = xcb.create_window(connection, 0, window, rootWindow(), 0, 0, 1, 1, 0, WINDOW_CLASS_INPUT_ONLY, 0, 0, null);
    _ = xcb.flush(connection);
    const thread = std.Thread.spawn(.{ .stack_size = 1 << 20 }, serve, .{}) catch |err| {
        log.err("disabled, {s}", .{@errorName(err)});
        return false;
    };
    thread.detach();
    return true;
}

// answers every app that pastes, until xwayland goes away
fn serve() void {
    while (xcb.wait_for_event(connection)) |event| {
        defer std.c.free(event);
        // the top bit marks events sent by other clients
        if ((event.response_type & 0x7f) == SELECTION_REQUEST) answer(@ptrCast(@alignCast(event)));
    }
    log.warn("lost xwayland", .{});
}

fn answer(request: *const SelectionRequest) void {
    // old clients leave the property empty
    var property = if (request.property == 0) request.target else request.property;
    if (request.target == atoms.targets) {
        const offered = [_]Atom{ atoms.targets, atoms.utf8, ATOM_STRING };
        _ = xcb.change_property(connection, PROP_MODE_REPLACE, request.requestor, property, ATOM_ATOM, 32, offered.len, &offered);
    } else if (request.target == atoms.utf8 or request.target == ATOM_STRING) {
        acquire();
        _ = xcb.change_property(connection, PROP_MODE_REPLACE, request.requestor, property, request.target, 8, @intCast(text_length), &text_buffer);
        release();
    } else {
        // a property of 0 tells the requestor that format isn't available
        property = 0;
    }
    const notify: SelectionNotify = .{
        .time = request.time,
        .requestor = request.requestor,
        .selection = request.selection,
        .target = request.target,
        .property = property,
    };
    _ = xcb.send_event(connection, 0, request.requestor, 0, &notify);
    _ = xcb.flush(connection);
}

fn connect() ?*Connection {
    const opened = xcb.connect(null, null);
    if (xcb.connection_has_error(opened) != 0) {
        xcb.disconnect(opened);
        return null;
    }
    return opened;
}

fn rootWindow() Window {
    return xcb.setup_roots_iterator(xcb.get_setup(connection)).data.root;
}

fn internAtom(name: []const u8) ?Atom {
    const cookie = xcb.intern_atom(connection, 0, @intCast(name.len), name.ptr);
    const reply = xcb.intern_atom_reply(connection, cookie, null) orelse return null;
    defer std.c.free(reply);
    return reply.atom;
}
