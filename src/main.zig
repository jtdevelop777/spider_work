const std = @import("std");

extern "c" fn sqlite3_open(filename: [*:0]const u8, ppDb: *?*anyopaque) c_int;
extern "c" fn sqlite3_close(db: ?*anyopaque) c_int;
extern "c" fn sqlite3_exec(
    db: ?*anyopaque,
    sql: [*:0]const u8,
    callback: ?*const fn (?*anyopaque, c_int, [*c][*c]u8, [*c][*c]u8) callconv(.c) c_int,
    arg: ?*anyopaque,
    errmsg: *?[*c]u8,
) c_int;
extern "c" fn sqlite3_free(ptr: ?*anyopaque) void;

extern "c" fn zmq_ctx_new() ?*anyopaque;
extern "c" fn zmq_ctx_term(ctx: ?*anyopaque) c_int;
extern "c" fn zmq_socket(ctx: ?*anyopaque, @"type": c_int) ?*anyopaque;
extern "c" fn zmq_close(s: ?*anyopaque) c_int;
extern "c" fn zmq_bind(s: ?*anyopaque, addr: [*:0]const u8) c_int;
extern "c" fn zmq_send(s: ?*anyopaque, buf: ?*const anyopaque, len: usize, flags: c_int) c_int;

extern "c" fn time(tloc: ?*c_long) c_long;
extern "c" fn getenv(name: [*:0]const u8) ?[*:0]u8;
extern "c" fn socket(domain: c_int, @"type": c_int, protocol: c_int) c_int;
extern "c" fn setsockopt(sockfd: c_int, level: c_int, optname: c_int, optval: ?*const anyopaque, optlen: u32) c_int;
extern "c" fn bind(sockfd: c_int, addr: ?*const anyopaque, addrlen: u32) c_int;
extern "c" fn listen(sockfd: c_int, backlog: c_int) c_int;
extern "c" fn accept(sockfd: c_int, addr: ?*anyopaque, addrlen: ?*u32) c_int;
extern "c" fn read(fd: c_int, buf: ?*anyopaque, count: usize) isize;
extern "c" fn write(fd: c_int, buf: ?*const anyopaque, count: usize) isize;
extern "c" fn close(fd: c_int) c_int;
extern "c" fn htons(hostshort: u16) u16;

const SQLITE_OK: c_int = 0;
const ZMQ_PUB: c_int = 1;
const ZMQ_DONTWAIT: c_int = 1;

const AF_INET: c_int = 2;
const SOCK_STREAM: c_int = 1;
const SOL_SOCKET: c_int = 1;
const SO_REUSEADDR: c_int = 2;

const SockAddrIn = extern struct {
    sin_family: u16,
    sin_port: u16,
    sin_addr: u32,
    sin_zero: [8]u8,
};

const AppState = struct {
    db: ?*anyopaque,
    zmq_ctx: ?*anyopaque,
    zmq_pub: ?*anyopaque,
    port: u16,

    fn init(port: u16, db_path: [:0]const u8, zmq_endpoint: [:0]const u8) !AppState {
        var db_ptr: ?*anyopaque = null;
        if (sqlite3_open(db_path.ptr, &db_ptr) != SQLITE_OK or db_ptr == null) {
            if (db_ptr) |p| _ = sqlite3_close(p);
            return error.SqliteOpenFailed;
        }
        const db = db_ptr.?;

        const create_sql: [:0]const u8 =
            \\CREATE TABLE IF NOT EXISTS spider_events (
            \\    id INTEGER PRIMARY KEY AUTOINCREMENT,
            \\    port INTEGER NOT NULL,
            \\    path TEXT NOT NULL,
            \\    status TEXT NOT NULL,
            \\    created_at INTEGER NOT NULL
            \\);
        ;
        var err_msg: ?[*c]u8 = null;
        if (sqlite3_exec(db, create_sql.ptr, null, null, &err_msg) != SQLITE_OK) {
            if (err_msg) |m| sqlite3_free(@ptrCast(m));
            _ = sqlite3_close(db);
            return error.SqliteExecFailed;
        }

        const ctx = zmq_ctx_new() orelse {
            _ = sqlite3_close(db);
            return error.ZmqCtxFailed;
        };

        const pub_sock = zmq_socket(ctx, ZMQ_PUB) orelse {
            _ = zmq_ctx_term(ctx);
            _ = sqlite3_close(db);
            return error.ZmqSocketFailed;
        };

        if (zmq_bind(pub_sock, zmq_endpoint.ptr) != 0) {
            _ = zmq_close(pub_sock);
            _ = zmq_ctx_term(ctx);
            _ = sqlite3_close(db);
            return error.ZmqBindFailed;
        }

        return AppState{
            .db = db,
            .zmq_ctx = ctx,
            .zmq_pub = pub_sock,
            .port = port,
        };
    }

    fn deinit(self: *AppState) void {
        if (self.zmq_pub) |s| _ = zmq_close(s);
        if (self.zmq_ctx) |ctx| _ = zmq_ctx_term(ctx);
        if (self.db) |db| _ = sqlite3_close(db);
    }

    fn logAndPublish(self: *AppState, alloc: std.mem.Allocator, path: []const u8, status: []const u8) void {
        const now: c_long = time(null);

        var sql_stack: [512]u8 = undefined;
        const sql_slice = std.fmt.bufPrint(
            &sql_stack,
            "INSERT INTO spider_events (port, path, status, created_at) VALUES ({d}, '{s}', '{s}', {d});",
            .{ self.port, path, status, now },
        ) catch return;
        if (sql_slice.len >= sql_stack.len) return;
        sql_stack[sql_slice.len] = 0;
        const sql_z: [:0]const u8 = sql_stack[0..sql_slice.len :0];

        var err_msg: ?[*c]u8 = null;
        if (sqlite3_exec(self.db, sql_z.ptr, null, null, &err_msg) != SQLITE_OK) {
            if (err_msg) |m| sqlite3_free(@ptrCast(m));
        }

        const msg = std.fmt.allocPrint(
            alloc,
            "{{\"port\":{d},\"path\":\"{s}\",\"status\":\"{s}\",\"ts\":{d}}}",
            .{ self.port, path, status, now },
        ) catch return;
        defer alloc.free(msg);

        if (self.zmq_pub) |pub_sock| {
            _ = zmq_send(pub_sock, msg.ptr, msg.len, ZMQ_DONTWAIT);
        }
    }
};

fn parsePortFromEnv() u16 {
    if (getenv("SPIDER_PORT")) |val_ptr| {
        const val = std.mem.span(val_ptr);
        return std.fmt.parseInt(u16, val, 10) catch 8090;
    }
    return 8090;
}

fn extractRequestPath(raw_req: []const u8) []const u8 {
    const first_line_end = std.mem.indexOf(u8, raw_req, "\r\n") orelse raw_req.len;
    const first_line = raw_req[0..first_line_end];
    var parts = std.mem.tokenizeScalar(u8, first_line, ' ');
    _ = parts.next();
    return parts.next() orelse "/";
}

fn writeAllFd(fd: c_int, data: []const u8) void {
    var sent: usize = 0;
    while (sent < data.len) {
        const n = write(fd, data[sent..].ptr, data[sent..].len);
        if (n <= 0) return;
        sent += @intCast(n);
    }
}

fn handleClient(state: *AppState, alloc: std.mem.Allocator, client_fd: c_int) void {
    defer _ = close(client_fd);

    var buf: [2048]u8 = undefined;
    const n = read(client_fd, &buf, buf.len);
    if (n <= 0) return;
    const len: usize = @intCast(n);

    const path = extractRequestPath(buf[0..len]);
    state.logAndPublish(alloc, path, "ok");

    var body_buf: [256]u8 = undefined;
    const body = std.fmt.bufPrint(&body_buf, "{{\"port\":{d},\"path\":\"{s}\",\"status\":\"ok\"}}\n", .{ state.port, path }) catch return;

    var resp_buf: [512]u8 = undefined;
    const resp = std.fmt.bufPrint(
        &resp_buf,
        "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
        .{ body.len, body },
    ) catch return;

    writeAllFd(client_fd, resp);
}

pub fn main() !void {
    var debug_alloc = std.heap.DebugAllocator(.{}).init;
    defer _ = debug_alloc.deinit();
    const alloc = debug_alloc.allocator();

    const port = parsePortFromEnv();

    var zmq_ep_buf: [64]u8 = undefined;
    const zmq_ep_slice = try std.fmt.bufPrint(&zmq_ep_buf, "tcp://0.0.0.0:{d}", .{port + 1000});
    if (zmq_ep_slice.len >= zmq_ep_buf.len) return error.EndpointTooLong;
    zmq_ep_buf[zmq_ep_slice.len] = 0;
    const zmq_ep: [:0]const u8 = zmq_ep_buf[0..zmq_ep_slice.len :0];

    var state = try AppState.init(port, "/mnt/dev/spider_work/spider_logs.db", zmq_ep);
    defer state.deinit();

    const sock_fd = socket(AF_INET, SOCK_STREAM, 0);
    if (sock_fd < 0) return error.SocketFailed;
    defer _ = close(sock_fd);

    const opt_val: c_int = 1;
    _ = setsockopt(sock_fd, SOL_SOCKET, SO_REUSEADDR, &opt_val, @sizeOf(c_int));

    const addr = SockAddrIn{
        .sin_family = @intCast(AF_INET),
        .sin_port = htons(port),
        .sin_addr = 0,
        .sin_zero = .{ 0, 0, 0, 0, 0, 0, 0, 0 },
    };
    if (bind(sock_fd, &addr, @sizeOf(SockAddrIn)) < 0) return error.BindFailed;
    if (listen(sock_fd, 16) < 0) return error.ListenFailed;

    std.debug.print("spider_node listening on HTTP :{d} and ZMQ {s}\n", .{ port, zmq_ep });

    while (true) {
        const client_fd = accept(sock_fd, null, null);
        if (client_fd < 0) {
            std.debug.print("accept error: fd={d}\n", .{client_fd});
            continue;
        }
        handleClient(&state, alloc, client_fd);
    }
}
