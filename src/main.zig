const std = @import("std");

const allocator = std.testing.allocator;

// This wouldnt be generic in grug,
// it is here bc im running with no parser
// base type would be the actual id and data
pub fn GrugId(comptime BaseType: type) type {
    return extern struct {
        // Object metadata, this keeps it all in
        // one pointer, IE. rc exists next to data
        // in memory
        const Data = extern struct {
            cycle_count: usize = 0,
            rc: usize = 0,
            data: BaseType,
        };

        data: ?*Data,

        const Self = @This();

        const none: Self = .{ .data = null };

        // Create a grug id (id problaby call this grug_create_id(usize size, void *data) or smth)
        pub fn init(data: BaseType) !Self {
            // clone the data since its in stack
            // really this can be done by caller,
            // but it was cleaner here for me
            // Type dosent have to be a slice aswell,
            // void* would work in C
            const child_data = try allocator.create(Data);
            child_data.* = .{
                .data = data,
            };

            return .{
                .data = child_data,
            };
        }

        pub fn value(self: *const Self) *BaseType {
            return &self.data.?.data;
        }

        pub fn set(old_value: *Self, new_value: Self) void {
            // We need to ref first in the case that
            // old_value == new_value and rc == 0
            new_value.ref();

            old_value.unref();

            old_value.* = new_value;
        }

        pub fn ref(self: Self) void {
            if (self.data == null) return;

            self.data.?.rc += 1;
        }

        pub fn unref(self: *Self) void {
            if (self.data == null) return;

            self.data.?.rc -= 1;
            if (self.data.?.rc < 1) {
                std.log.info("free {any}", .{self.data});

                allocator.destroy(self.data.?);
                self.data = null;

                return;
            }
        }
    };
}

// RC implementation sanity tests
test "grug id constructs and destructs" {
    var foo: GrugId(usize) = .none;
    defer foo.unref();

    foo.set(try .init(69));
}

test "grug id reassigns" {
    const data: usize = 69;

    var foo: GrugId(usize) = .none;
    defer foo.unref();

    var bar: GrugId(usize) = .none;
    defer bar.unref();

    foo.set(try .init(data));
    bar.set(foo);
}

// Actual grug related tests

test "grug example" {
    // Mocks this grug code:
    // v: Vertex = vertex(1, 2) // Member variable
    //
    // on_spawn() {
    //     v2: Vertex = v;
    //     print_vertex(v2)
    //
    //     v2 = vertex(3, 4)
    //     print_vertex(v2)
    //
    //     print_color(color(10, 20, 30))
    // }

    // Defined in game
    const Game = struct {
        const Vertex = extern struct {
            x: f32,
            y: f32,
        };

        const Color = extern struct {
            r: f32,
            g: f32,
            b: f32,
        };

        // Wrapper for void* (this is like this to prove GrugId is
        // a complete abstraction IE. its members can move/change)
        pub const ID = enum(usize) {
            none = @bitCast(GrugId(Vertex).none),
            _,

            pub fn set(self: *ID, other: ID) !void {
                const selfGrugId: *GrugId(Vertex) = @ptrCast(self);
                const otherGrugId: *const GrugId(Vertex) = @ptrCast(&other);

                return selfGrugId.set(otherGrugId.*);
            }

            pub fn ref(self: *ID) void {
                const selfGrugId: *GrugId(Vertex) = @ptrCast(self);

                return selfGrugId.ref();
            }

            // we need 2 unrefs bc free requires proper size
            // free in zig, c is immune to this
            pub fn unref_vertex(self: *ID) void {
                const selfGrugId: *GrugId(Vertex) = @ptrCast(self);

                return selfGrugId.unref();
            }

            pub fn unref_color(self: *ID) void {
                const selfGrugId: *GrugId(Color) = @ptrCast(self);

                return selfGrugId.unref();
            }

            pub fn value_vertex(self: *const ID) *Vertex {
                const selfGrugId: *const GrugId(Vertex) = @ptrCast(self);

                return selfGrugId.value();
            }

            pub fn value_color(self: *const ID) *Color {
                const selfGrugId: *const GrugId(Color) = @ptrCast(self);

                return selfGrugId.value();
            }
        };

        // our game functions

        // vertex constructor
        pub fn fn_vertex(x: f32, y: f32) ID {
            const result: *const ID = @ptrCast(&GrugId(Vertex).init(.{ .x = x, .y = y }));
            return result.*;
        }

        // vertex printer
        // expected is for testing
        pub fn fn_print_vertex(vertex: ID, expected: Vertex) !void {
            try std.testing.expectEqual(vertex.value_vertex().*, expected);
        }

        // color constructor
        pub fn fn_color(r: f32, g: f32, b: f32) ID {
            const result: *const ID = @ptrCast(&GrugId(Color).init(.{ .r = r, .g = g, .b = b }));
            return result.*;
        }

        // color printer
        // expected is for testing
        pub fn fn_print_color(color: ID, expected: Color) !void {
            try std.testing.expectEqual(color.value_color().*, expected);
        }
    };

    // This is the grug code
    const ExampleEntity = struct {
        v: Game.ID = .none,

        const ExampleEntity = @This();

        // This function would be emitted by grug
        pub fn init_globals(me: *ExampleEntity) !void {
            // GRUG: v: Vertex = vertex(1, 2)
            try me.v.set(Game.fn_vertex(1, 2));
        }

        // GRUG: fn on_spawn() {
        pub fn on_spawn(me: *ExampleEntity) !void {
            // GRUG:    v2: Vertex = v
            var v2: Game.ID = .none;
            try v2.set(me.v);

            // GRUG:    print_vertex(v2)
            try Game.fn_print_vertex(v2, .{ .x = 1, .y = 2 });

            // GRUG:    v2 = vertex(3, 4)
            try v2.set(Game.fn_vertex(3, 4));

            // GRUG:    print_vertex(v2)
            try Game.fn_print_vertex(v2, .{ .x = 3, .y = 4 });

            // GRUG:    print_color(color(10, 20, 30))
            // this would be emitted by grug
            {
                var anon_color: Game.ID = .none;
                try anon_color.set(Game.fn_color(10, 20, 30));
                defer anon_color.unref_color();

                try Game.fn_print_color(anon_color, .{ .r = 10, .g = 20, .b = 30 });
            }

            // GRUG: }
            // This would be emitted by grug
            v2.unref_vertex();
        }

        // This function would be emitted by grug
        pub fn deinit_globals(me: *ExampleEntity) !void {
            me.v.unref_vertex();
        }
    };

    // This is how the game calls stuff
    {
        // init globals
        var entity: ExampleEntity = .{};
        try entity.init_globals();

        try entity.on_spawn();

        // eventually entity is destroyed
        try entity.deinit_globals();
    }
}
