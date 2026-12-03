const std = @import("std");
const hooks = @import("hooks.zig");
const log = @import("main.zig").log;

const ATOM_ATOM = 4;
const ATOM_STRING = 31;
const WINDOW_CLASS_INPUT_ONLY = 2;
const PROP_MODE_REPLACE = 0;
const SELECTION_REQUEST = 30;
const SELECTION_NOTIFY = 31;

// HACK: same as luajit, load at runtime to avoid it during build & non-catastrophic if missing
const lib_name = "libxcb.so.1";

const SetClipboardFn = *const fn (?*anyopaque, [*:0]const u8) callconv(.c) void;

const Connection = opaque {};
const Window = u32;
const Atom = u32;
const Cookie = extern struct { sequence: c_uint };

const Screen = extern struct { root: Window };
const ScreenIterator = extern struct { data: *Screen, rem: c_int, index: c_int };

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

// c functions without their xcb_ prefix, private ones are invisible to the loader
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

pub var real_set_clipboard: ?SetClipboardFn = null;

var state: enum { off, ready, failed } = .off;
var conn: *Connection = undefined;
var window: Window = 0;
var atoms: struct { clipboard: Atom, targets: Atom, utf8: Atom } = undefined;

var lock = std.atomic.Value(bool).init(false);
var text_buf: [1024]u8 = undefined;
var text_len: usize = 0;

pub fn setClipboardString(win: ?*anyopaque, text: [*:0]const u8) callconv(.c) void {
    if (real_set_clipboard) |f| f(win, text);
    const s = std.mem.span(text);
    if (!std.mem.startsWith(u8, s, "/execute in ")) return;
    if (state == .off) state = if (start()) .ready else .failed;
    if (state != .ready) return;

    while (lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
    text_len = @min(s.len, text_buf.len);
    @memcpy(text_buf[0..text_len], s[0..text_len]);
    lock.store(false, .release);

    _ = xcb.set_selection_owner(conn, window, atoms.clipboard, 0);
    _ = xcb.flush(conn);
}

fn start() bool {
    xcbLoad() catch |err| {
        log("clipboard: can't reach xwayland: {s}", .{@errorName(err)});
        return false;
    };
    conn = xcbConnect() orelse {
        log("clipboard: can't reach xwayland", .{});
        return false;
    };
    atoms = .{
        .clipboard = xcbAtom(conn, "CLIPBOARD") orelse return false,
        .targets = xcbAtom(conn, "TARGETS") orelse return false,
        .utf8 = xcbAtom(conn, "UTF8_STRING") orelse return false,
    };
    window = xcb.generate_id(conn);
    _ = xcb.create_window(conn, 0, window, xcbRoot(conn), 0, 0, 1, 1, 0, WINDOW_CLASS_INPUT_ONLY, 0, 0, null);
    _ = xcb.flush(conn);
    const thread = std.Thread.spawn(.{ .stack_size = 1 << 20 }, serve, .{}) catch |err| {
        log("clipboard: {s}", .{@errorName(err)});
        return false;
    };
    thread.detach();
    return true;
}

// serves all clipboard reqs
fn serve() void {
    while (xcb.wait_for_event(conn)) |e| {
        defer std.c.free(e);
        if ((e.response_type & 0x7f) == SELECTION_REQUEST) answer(@ptrCast(@alignCast(e)));
    }
    log("clipboard: lost xwayland", .{});
}

fn answer(req: *const SelectionRequest) void {
    // old clients leave the property empty
    var property = if (req.property == 0) req.target else req.property;
    if (req.target == atoms.targets) {
        const offered = [_]Atom{ atoms.targets, atoms.utf8, ATOM_STRING };
        _ = xcb.change_property(conn, PROP_MODE_REPLACE, req.requestor, property, ATOM_ATOM, 32, offered.len, &offered);
    } else if (req.target == atoms.utf8 or req.target == ATOM_STRING) {
        while (lock.cmpxchgWeak(false, true, .acquire, .monotonic) != null) std.atomic.spinLoopHint();
        _ = xcb.change_property(conn, PROP_MODE_REPLACE, req.requestor, property, req.target, 8, @intCast(text_len), &text_buf);
        lock.store(false, .release);
    } else {
        property = 0;
    }
    const notify: SelectionNotify = .{ .time = req.time, .requestor = req.requestor, .selection = req.selection, .target = req.target, .property = property };
    _ = xcb.send_event(conn, 0, req.requestor, 0, &notify);
    _ = xcb.flush(conn);
}

fn xcbLoad() !void {
    const handle = hooks.dlopen(lib_name, @bitCast(std.c.RTLD{ .NOW = true })) orelse return error.XcbNotFound;
    inline for (@typeInfo(xcb).@"struct".decl_names) |name| {
        const ptr = hooks.dlsym(handle, "xcb_" ++ name) orelse return error.MissingFunction;
        @field(xcb, name) = @ptrCast(@alignCast(ptr));
    }
}

fn xcbConnect() ?*Connection {
    const c = xcb.connect(null, null);
    if (xcb.connection_has_error(c) != 0) {
        xcb.disconnect(c);
        return null;
    }
    return c;
}

fn xcbRoot(c: *Connection) Window {
    return xcb.setup_roots_iterator(xcb.get_setup(c)).data.root;
}

fn xcbAtom(c: *Connection, name: []const u8) ?Atom {
    const reply = xcb.intern_atom_reply(c, xcb.intern_atom(c, 0, @intCast(name.len), name.ptr), null) orelse return null;
    defer std.c.free(reply);
    return reply.atom;
}
