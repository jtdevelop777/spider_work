const std = @import("std");
const linux = std.os.linux;

fn extractAttr(tag_slice: []const u8, key: []const u8) ?[]const u8 {
    var buf: [128]u8 = undefined;
    const pat = std.fmt.bufPrint(&buf, "{s}=\"", .{key}) catch return null;
    const start_key = std.mem.indexOf(u8, tag_slice, pat) orelse return null;
    const val_start = start_key + pat.len;
    const val_rel_end = std.mem.indexOfScalar(u8, tag_slice[val_start..], '"') orelse return null;
    return tag_slice[val_start .. val_start + val_rel_end];
}

fn readAllFd(allocator: std.mem.Allocator, fd: linux.fd_t) ![]u8 {
    var list: std.ArrayList(u8) = .empty;
    var buf: [4096]u8 = undefined;
    while (true) {
        const rc = linux.read(fd, &buf, buf.len);
        const signed: isize = @bitCast(rc);
        if (signed < 0) return error.ReadFailed;
        const n: usize = @intCast(signed);
        if (n == 0) break;
        try list.appendSlice(allocator, buf[0..n]);
    }
    return list.toOwnedSlice(allocator);
}

fn writeAllFd(fd: linux.fd_t, data: []const u8) !void {
    var sent: usize = 0;
    while (sent < data.len) {
        const rc = linux.write(fd, data[sent..].ptr, data.len - sent);
        const signed: isize = @bitCast(rc);
        if (signed <= 0) return error.WriteFailed;
        sent += @intCast(signed);
    }
}

fn appendSqlEscaped(allocator: std.mem.Allocator, list: *std.ArrayList(u8), s: []const u8) !void {
    try list.append(allocator, '\'');
    for (s) |ch| {
        if (ch == '\'') {
            try list.appendSlice(allocator, "''");
        } else {
            try list.append(allocator, ch);
        }
    }
    try list.append(allocator, '\'');
}

pub fn main() !void {
    var arena = std.heap.ArenaAllocator.init(std.heap.page_allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const xml_path: [:0]const u8 = "/mnt/script_sdr/zedboard_iio.xml";
    const out_sql_path: [:0]const u8 = "/tmp/spider_work/db/import_iio.sql";

    const in_rc = linux.openat(linux.AT.FDCWD, xml_path.ptr, .{ .ACCMODE = .RDONLY }, 0);
    const in_signed: isize = @bitCast(in_rc);
    if (in_signed < 0) return error.OpenXmlFailed;
    const in_fd: linux.fd_t = @intCast(in_signed);
    defer _ = linux.close(in_fd);

    const xml_data = try readAllFd(allocator, in_fd);

    var sql_buf: std.ArrayList(u8) = .empty;
    try sql_buf.appendSlice(
        allocator,
        \\PRAGMA journal_mode = WAL;
        \\PRAGMA busy_timeout = 5000;
        \\CREATE TABLE IF NOT EXISTS sdr_params (
        \\    id INTEGER PRIMARY KEY AUTOINCREMENT,
        \\    context_id TEXT NOT NULL,
        \\    device_name TEXT NOT NULL,
        \\    attr_type TEXT NOT NULL,
        \\    attr_name TEXT NOT NULL,
        \\    value_text TEXT DEFAULT '',
        \\    sync_status TEXT DEFAULT 'pending',
        \\    UNIQUE(context_id, device_name, attr_type, attr_name)
        \\);
        \\BEGIN TRANSACTION;
        \\
    ,
    );

    var context_id: []const u8 = "local:";
    var current_dev_id: []const u8 = "";
    var current_dev_name: []const u8 = "";
    var current_ch_id: []const u8 = "";
    var current_ch_prefix: []const u8 = "in";
    var in_channel: bool = false;
    var count: usize = 0;

    var pos: usize = 0;
    while (pos < xml_data.len) {
        const lt = std.mem.indexOfScalarPos(u8, xml_data, pos, '<') orelse break;
        const gt = std.mem.indexOfScalarPos(u8, xml_data, lt + 1, '>') orelse break;
        const tag_body = std.mem.trim(u8, xml_data[lt + 1 .. gt], " \t\r\n/");
        pos = gt + 1;

        if (tag_body.len == 0 or tag_body[0] == '?' or tag_body[0] == '!') continue;

        if (tag_body[0] == '/') {
            const close_name = std.mem.trim(u8, tag_body[1..], " \t\r\n");
            if (std.mem.eql(u8, close_name, "channel")) {
                in_channel = false;
                current_ch_id = "";
            } else if (std.mem.eql(u8, close_name, "device")) {
                in_channel = false;
                current_dev_id = "";
                current_dev_name = "";
            }
            continue;
        }

        var space_idx = tag_body.len;
        for (tag_body, 0..) |ch_byte, idx| {
            if (ch_byte == ' ' or ch_byte == '\t' or ch_byte == '\r' or ch_byte == '\n') {
                space_idx = idx;
                break;
            }
        }
        const tag_name = tag_body[0..space_idx];

        if (std.mem.eql(u8, tag_name, "context")) {
            if (extractAttr(tag_body, "name")) |ctx_name| {
                context_id = ctx_name;
            }
        } else if (std.mem.eql(u8, tag_name, "device")) {
            current_dev_id = extractAttr(tag_body, "id") orelse "";
            current_dev_name = extractAttr(tag_body, "name") orelse current_dev_id;
            in_channel = false;
        } else if (std.mem.eql(u8, tag_name, "channel")) {
            current_ch_id = extractAttr(tag_body, "id") orelse "";
            const ch_type = extractAttr(tag_body, "type") orelse "input";
            current_ch_prefix = if (std.mem.eql(u8, ch_type, "output")) "out" else "in";
            in_channel = true;
        } else if (std.mem.eql(u8, tag_name, "attribute")) {
            if (extractAttr(tag_body, "name")) |attr_name| {
                const full_name = if (in_channel)
                    try std.fmt.allocPrint(allocator, "{s}_{s}_{s}", .{ current_ch_prefix, current_ch_id, attr_name })
                else
                    attr_name;
                const a_type = if (in_channel) "channel" else "device";

                try sql_buf.appendSlice(allocator, "INSERT OR IGNORE INTO sdr_params (context_id, device_name, attr_type, attr_name, value_text, sync_status) VALUES (");
                try appendSqlEscaped(allocator, &sql_buf, context_id);
                try sql_buf.appendSlice(allocator, ", ");
                try appendSqlEscaped(allocator, &sql_buf, current_dev_name);
                try sql_buf.appendSlice(allocator, ", ");
                try appendSqlEscaped(allocator, &sql_buf, a_type);
                try sql_buf.appendSlice(allocator, ", ");
                try appendSqlEscaped(allocator, &sql_buf, full_name);
                try sql_buf.appendSlice(allocator, ", '', 'pending');\n");
                count += 1;
            }
        } else if (std.mem.eql(u8, tag_name, "debug-attribute")) {
            if (extractAttr(tag_body, "name")) |attr_name| {
                try sql_buf.appendSlice(allocator, "INSERT OR IGNORE INTO sdr_params (context_id, device_name, attr_type, attr_name, value_text, sync_status) VALUES (");
                try appendSqlEscaped(allocator, &sql_buf, context_id);
                try sql_buf.appendSlice(allocator, ", ");
                try appendSqlEscaped(allocator, &sql_buf, current_dev_name);
                try sql_buf.appendSlice(allocator, ", 'debug', ");
                try appendSqlEscaped(allocator, &sql_buf, attr_name);
                try sql_buf.appendSlice(allocator, ", '', 'pending');\n");
                count += 1;
            }
        }
    }

    try sql_buf.appendSlice(allocator, "COMMIT;\n");

    const out_rc = linux.openat(
        linux.AT.FDCWD,
        out_sql_path.ptr,
        .{ .ACCMODE = .WRONLY, .CREAT = true, .TRUNC = true },
        0o644,
    );
    const out_signed: isize = @bitCast(out_rc);
    if (out_signed < 0) return error.OpenSqlFailed;
    const out_fd: linux.fd_t = @intCast(out_signed);
    defer _ = linux.close(out_fd);

    try writeAllFd(out_fd, sql_buf.items);
    std.debug.print("สร้างไฟล์ SQL สำเร็จทั้งหมด {d} รายการ -> {s}\n", .{ count, out_sql_path });
}
