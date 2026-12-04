const game = @import("../game.zig");

pub const functions = .{
    .{ "state", state },
};

// "inworld", "unpaused", changed_at or "generating", 45, changed_at or "title", nil, changed_at
fn state() struct { game.Screen, game.Detail, f64 } {
    const snapshot = game.state();
    return .{ snapshot.state.screen, snapshot.state.detail, snapshot.changed_at };
}
