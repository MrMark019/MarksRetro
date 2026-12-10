const std = @import("std");
const config = @import("../core/config.zig");
const transport = @import("../transport/transport.zig");
const builtin = @import("builtin");
const windows_xp = @import("windows_xp.zig");
// FIX 5: Import shared JSON utilities
const json_utils = @import("../utils/json.zig");
// Fork v3.3: encoding safety net for tool outputs
const encoding = @import("../utils/encoding.zig");

/// Function pointer type for tool execution
const ToolFn = *const fn (allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) anyerror![]const u8;

/// Registered tool entry
const ToolEntry = struct {
    name: []const u8,
    description: []const u8,
    parameters_json: []const u8,
    execute: ToolFn,
    enabled: bool,
    // Fork v2: mutating tools (exec/file_write) are hidden+denied in plan mode
    mutating: bool = false,
};

pub const ToolRegistry = struct {
    allocator: std.mem.Allocator,
    cfg: *config.Config,
    tools: std.ArrayList(ToolEntry),
    _cached_defs: ?[]transport.ToolDef = null,
    _cached_ro: bool = false,
    _cache_dirty: bool = true,

    pub fn init(allocator: std.mem.Allocator, cfg: *config.Config) ToolRegistry {
        return .{
            .allocator = allocator,
            .cfg = cfg,
            .tools = std.ArrayList(ToolEntry).initCapacity(allocator, 0) catch unreachable,
        };
    }

    pub fn deinit(self: *ToolRegistry) void {
        if (self._cached_defs) |defs| {
            self.allocator.free(defs);
        }
        self.tools.deinit(self.allocator);
    }

    /// Register all built-in tools based on config
    pub fn registerBuiltins(self: *ToolRegistry) !void {
        self._cache_dirty = true;

        // FIX 2: Windows XP tools registered only on Windows; generic system_info only on non-Windows
        if (builtin.os.tag == .windows) {
            // ── Windows XP Specific Tools ──
            try self.tools.append(self.allocator, .{
                .name = "system_info",
                .description = "Get detailed Windows system information: OS version, RAM, CPU, uptime, patches. Essential for diagnostics.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolSystemInfo,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "list_processes",
                .description = "List all running processes with PID, memory usage, and name. Use to identify resource-heavy processes.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolListProcesses,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "network_status",
                .description = "Show active network connections, listening ports, and connection states. Use for network diagnostics.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolNetworkStatus,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "network_config",
                .description = "Show network adapter configuration: IP address, subnet mask, gateway, DNS servers, MAC address.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolNetworkConfig,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "check_disk_space",
                .description = "Check available disk space on a specific drive. Essential for monitoring storage.",
                .parameters_json =
                \\{"type":"object","properties":{"drive":{"type":"string","description":"Drive letter (e.g., C:, D:)","default":"C:"}},"required":[]}
                ,
                .execute = &windows_xp.toolCheckDiskSpace,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "list_services",
                .description = "List all currently running Windows services. Use to check service status.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolListServices,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "ping_host",
                .description = "Ping a host to test network connectivity and measure latency. Use for network troubleshooting.",
                .parameters_json =
                \\{"type":"object","properties":{"host":{"type":"string","description":"Hostname or IP address to ping"},"count":{"type":"integer","description":"Number of ping requests (1-10, default 4)"}},"required":["host"]}
                ,
                .execute = &windows_xp.toolPingHost,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "get_service_details",
                .description = "Get detailed information about a specific Windows service: state, status, dependencies.",
                .parameters_json =
                \\{"type":"object","properties":{"service_name":{"type":"string","description":"Name of the service to query"}},"required":["service_name"]}
                ,
                .execute = &windows_xp.toolGetServiceDetails,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "check_memory_usage",
                .description = "Check total and available physical memory (RAM). Critical for performance diagnostics.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolCheckMemoryUsage,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "diagnose_high_cpu",
                .description = "Analyze processes by CPU usage and provide recommendations. Use when system is slow.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &windows_xp.toolDiagnoseHighCPU,
                .enabled = true,
            });

            try self.tools.append(self.allocator, .{
                .name = "test_echo",
                .description = "Simple test tool that echoes back a message. Use to verify tool execution works.",
                .parameters_json =
                \\{"type":"object","properties":{"message":{"type":"string","description":"Message to echo back"}},"required":["message"]}
                ,
                .execute = &windows_xp.toolTestEcho,
                .enabled = true,
            });
        } else {
            // FIX 2: Generic system_info only on non-Windows platforms
            try self.tools.append(self.allocator, .{
                .name = "system_info",
                .description = "Get basic system information: OS, architecture, memory, disk space.",
                .parameters_json =
                \\{"type":"object","properties":{}}
                ,
                .execute = &toolSystemInfo,
                .enabled = true,
            });
        }

        // ── exec: run a shell command ──
        if (self.cfg.tool_exec_enabled) {
            try self.tools.append(self.allocator, .{
                .name = "exec",
                .description = "Execute a shell command on the local system. Use for system administration, diagnostics, and automation.",
                .parameters_json =
                \\{"type":"object","properties":{"command":{"type":"string","description":"The shell command to execute"}},"required":["command"]}
                ,
                .execute = &toolExec,
                .enabled = true,
                .mutating = true,
            });
        }

        // ── file_read: read a file ──
        if (self.cfg.tool_file_read_enabled) {
            try self.tools.append(self.allocator, .{
                .name = "file_read",
                .description = "Read the contents of a file. Use for log analysis, config inspection, data extraction.",
                .parameters_json =
                \\{"type":"object","properties":{"path":{"type":"string","description":"Path to the file to read"},"max_lines":{"type":"integer","description":"Maximum number of lines to read (default: 100)"}},"required":["path"]}
                ,
                .execute = &toolFileRead,
                .enabled = true,
            });
        }

        // ── view_image: let the model SEE an image (v3.7.1) ──
        if (self.cfg.tool_file_read_enabled) {
            try self.tools.append(self.allocator, .{
                .name = "view_image",
                .description = "Show an image file (PNG/JPEG/GIF/WebP, max 3MB) to the model: the picture is injected into the conversation and you will SEE it in the next round. Use whenever you must inspect a screenshot, photo or diagram found on disk.",
                .parameters_json =
                \\{"type":"object","properties":{"path":{"type":"string","description":"Path to the image file to view"}},"required":["path"]}
                ,
                .execute = &toolViewImage,
                .enabled = true,
            });
        }

        // ── file_write: write a file ──
        if (self.cfg.tool_file_write_enabled) {
            try self.tools.append(self.allocator, .{
                .name = "file_write",
                .description = "Write content to a file. Use for generating reports, configs, logs.",
                .parameters_json =
                \\{"type":"object","properties":{"path":{"type":"string","description":"Path to the file to write"},"content":{"type":"string","description":"Content to write"}},"required":["path","content"]}
                ,
                .execute = &toolFileWrite,
                .enabled = true,
                .mutating = true,
            });
        }

        // ── alert: send an alert/notification ──
        if (self.cfg.tool_alert_enabled) {
            try self.tools.append(self.allocator, .{
                .name = "alert",
                .description = "Send an alert or notification. Output goes to stdout or a file.",
                .parameters_json =
                \\{"type":"object","properties":{"level":{"type":"string","enum":["info","warning","critical"],"description":"Alert severity level"},"message":{"type":"string","description":"Alert message"}},"required":["level","message"]}
                ,
                .execute = &toolAlert,
                .enabled = true,
            });
        }

        // ── list_dir: list directory contents ──
        if (self.cfg.tool_list_dir_enabled) {
            try self.tools.append(self.allocator, .{
                .name = "list_dir",
                .description = "List files and directories in a given path. Use to explore the filesystem.",
                .parameters_json =
                \\{"type":"object","properties":{"path":{"type":"string","description":"Path to the directory to list"}},"required":["path"]}
                ,
                .execute = &toolListDir,
                .enabled = true,
            });
        }
    }

    /// Register a custom tool
    pub fn register(self: *ToolRegistry, entry: ToolEntry) !void {
        self._cache_dirty = true;
        try self.tools.append(self.allocator, entry);
    }

    /// Get tool definitions for the API (function calling schema)
    /// Fork v2: read_only=true excludes mutating tools (plan mode).
    pub fn getToolDefs(self: *ToolRegistry, read_only: bool) ?[]const transport.ToolDef {
        if (self.tools.items.len == 0) return null;

        if (!self._cache_dirty and self._cached_ro == read_only) {
            return self._cached_defs;
        }

        if (self._cached_defs) |old| {
            self.allocator.free(old);
        }

        var count: usize = 0;
        for (self.tools.items) |t| {
            if (t.enabled and !(read_only and t.mutating)) count += 1;
        }
        if (count == 0) return null;

        var defs = self.allocator.alloc(transport.ToolDef, count) catch return null;
        var idx: usize = 0;
        for (self.tools.items) |t| {
            if (t.enabled and !(read_only and t.mutating)) {
                defs[idx] = .{
                    .name = t.name,
                    .description = t.description,
                    .parameters_json = t.parameters_json,
                };
                idx += 1;
            }
        }
        self._cached_defs = defs;
        self._cached_ro = read_only;
        self._cache_dirty = false;
        return defs;
    }

    /// Fork v2: is this a mutating (write-capable) tool?
    pub fn isMutating(self: *const ToolRegistry, name: []const u8) bool {
        for (self.tools.items) |t| {
            if (std.mem.eql(u8, t.name, name)) return t.mutating;
        }
        return false;
    }

    /// Execute a tool by name
    pub fn execute(self: *ToolRegistry, name: []const u8, arguments: []const u8) ![]const u8 {
        for (self.tools.items) |tool| {
            if (tool.enabled and std.mem.eql(u8, tool.name, name)) {
                return try tool.execute(self.allocator, arguments, self.cfg);
            }
        }
        return try std.fmt.allocPrint(self.allocator, "Error: unknown tool '{s}'.", .{name});
    }
};

// ─────────────────────────────────────────────
// Built-in tool implementations
// ─────────────────────────────────────────────

// FIX 3: Shared timeout helper for child processes
// Returns stdout, stderr, whether it timed out, and the exit code
pub fn waitWithTimeout(allocator: std.mem.Allocator, child: *std.process.Child, timeout_ms: u32) !struct { stdout: []const u8, stderr: []const u8, timed_out: bool, exit_code: u32 } {
    // Fork v3.5: single-threaded deadlock fix. Reading stdout to EOF *then*
    // stderr deadlocks whenever the child writes >4KB to stderr before
    // closing stdout (e.g. "dir /s" permission-denied spam on Win7): the
    // child blocks on the full stderr pipe, stdout never reaches EOF, and
    // the timeout below can never be reached. Callers must therefore merge
    // stderr into stdout at spawn time ("2>&1" + stderr_behavior=.Ignore);
    // a null stderr pipe is normal now.
    //
    // Fork v3.5b: oversized output is TRUNCATED, not failed — but we must
    // keep draining the pipe after the cap (a child blocked writing to a
    // full pipe we stopped reading would hang the wait below).
    const readCapped = struct {
        fn run(alloc: std.mem.Allocator, pipe: *std.fs.File, cap: usize) !struct { data: []u8, truncated: bool } {
            var list = std.ArrayList(u8).initCapacity(alloc, 16 * 1024) catch return error.OutOfMemory;
            var truncated = false;
            var scratch: [8192]u8 = undefined;
            while (true) {
                const n = pipe.read(&scratch) catch break;
                if (n == 0) break;
                if (list.items.len < cap) {
                    const room = cap - list.items.len;
                    const take_n = @min(room, n);
                    list.appendSlice(alloc, scratch[0..take_n]) catch {
                        truncated = true;
                    };
                    if (take_n < n) truncated = true;
                } else {
                    truncated = true; // drained but dropped
                }
            }
            var data = list.toOwnedSlice(alloc) catch return error.OutOfMemory;
            if (truncated) {
                // Fork v3.7: cap is 32KB now (was 1MB) -- one 1MB tool_result
                // saddled every later turn with ~550K real tokens and stalled
                // the whole session (field incident auto-1796881646).
                var tbuf: [128]u8 = undefined;
                const marker = std.fmt.bufPrint(&tbuf, "\n[output truncated at {d}KB -- re-run with narrower scope, or write to a file and read selectively]", .{cap / 1024}) catch "\n[output truncated]";
                data = std.mem.concat(alloc, u8, &.{ data, marker }) catch data;
            }
            return .{ .data = data, .truncated = truncated };
        }
    }.run;

    const stdout_res = try readCapped(allocator, &child.stdout.?, 32 * 1024);
    const stdout_raw = stdout_res.data;
    const stderr_raw = if (child.stderr) |*se|
        (try readCapped(allocator, se, 64 * 1024)).data
    else
        try allocator.dupe(u8, "");
    child.stderr = null; // consumed / absent; never double-read

    const stdout_data = encoding.toValidUtf8(allocator, stdout_raw) catch stdout_raw;
    if (stdout_data.ptr != stdout_raw.ptr) allocator.free(stdout_raw);
    const stderr_data = encoding.toValidUtf8(allocator, stderr_raw) catch stderr_raw;
    if (stderr_data.ptr != stderr_raw.ptr) allocator.free(stderr_raw);

    if (builtin.os.tag == .windows) {
        // Windows: use WaitForSingleObject with timeout
        const HANDLE = std.os.windows.HANDLE;
        const DWORD = std.os.windows.DWORD;
        const kernel32_ext = struct {
            extern "kernel32" fn WaitForSingleObject(hHandle: HANDLE, dwMilliseconds: DWORD) callconv(.winapi) DWORD;
            extern "kernel32" fn TerminateProcess(hProcess: HANDLE, uExitCode: u32) callconv(.winapi) i32;
        };
        const WAIT_TIMEOUT: DWORD = 0x00000102;

        const handle = child.id;
        const wait_result = kernel32_ext.WaitForSingleObject(handle, @as(DWORD, timeout_ms));

        if (wait_result == WAIT_TIMEOUT) {
            _ = kernel32_ext.TerminateProcess(handle, 1);
            _ = child.wait() catch {};
            return .{ .stdout = stdout_data, .stderr = stderr_data, .timed_out = true, .exit_code = 1 };
        }

        const term = try child.wait();
        const code: u32 = switch (term) {
            .Exited => |c| c,
            else => 1,
        };
        return .{ .stdout = stdout_data, .stderr = stderr_data, .timed_out = false, .exit_code = code };
    } else {
        // Non-Windows: pipes already drained above, wait with timeout
        // Zig 0.15.2: nanoTimestamp returns i128
        const start_ns: i128 = std.time.nanoTimestamp();
        const timeout_ns: i128 = @as(i128, timeout_ms) * std.time.ns_per_ms;

        // After pipes are drained, the process should finish soon.
        // Simple polling loop with timeout check.
        while (true) {
            const elapsed: i128 = std.time.nanoTimestamp() - start_ns;
            if (elapsed >= timeout_ns) {
                // Timeout: kill the process
                const pid = child.id;
                _ = std.posix.kill(pid, std.posix.SIG.KILL) catch {};
                _ = child.wait() catch {};
                return .{ .stdout = stdout_data, .stderr = stderr_data, .timed_out = true, .exit_code = 1 };
            }

            // Try to reap the child (non-blocking would be ideal, but since pipes are drained,
            // the process should exit quickly). Use child.wait() which is blocking but safe here.
            const term = child.wait() catch {
                return .{ .stdout = stdout_data, .stderr = stderr_data, .timed_out = false, .exit_code = 1 };
            };
            const code: u32 = switch (term) {
                .Exited => |c| c,
                else => 1,
            };
            return .{ .stdout = stdout_data, .stderr = stderr_data, .timed_out = false, .exit_code = code };
        }
    }
}

fn toolExec(allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) ![]const u8 {
    // FIX 5: Use shared JSON utility
    const command = try json_utils.extractJsonString(allocator, arguments, "command") orelse
        return try allocator.dupe(u8, "Error: missing 'command' argument.");
    defer allocator.free(command);

    // Security: validate against allowed_commands whitelist
    if (cfg.tool_exec_allowed_commands) |allowed| {
        var is_allowed = false;
        for (allowed) |pattern| {
            if (commandMatchesPattern(command, pattern)) {
                is_allowed = true;
                break;
            }
        }
        if (!is_allowed) {
            return try std.fmt.allocPrint(allocator, "Error: command '{s}' not in allowed_commands whitelist.", .{command});
        }
    }

    // Execute via child process
    // Fork v3.5: merge stderr into stdout ("2>&1") and ignore stdin — one
    // pipe only (deadlock-proof on single-threaded XP) and no chance for a
    // child command to steal the console keyboard.
    const win_cmd = if (builtin.os.tag == .windows)
        std.mem.concat(allocator, u8, &.{ command, " 2>&1" }) catch command
    else
        command;
    defer if (win_cmd.ptr != command.ptr) allocator.free(win_cmd);

    const shell = if (builtin.os.tag == .windows)
        &[_][]const u8{ "cmd.exe", "/C", win_cmd }
    else
        &[_][]const u8{ "/bin/sh", "-c", command };

    var child = std.process.Child.init(shell, allocator);
    child.stdout_behavior = .Pipe;
    child.stderr_behavior = .Ignore;
    child.stdin_behavior = .Ignore;

    try child.spawn();

    // FIX 3: Use timeout from config
    const timeout_ms = cfg.security_max_exec_timeout_ms;
    const result = try waitWithTimeout(allocator, &child, timeout_ms);
    const stdout = result.stdout;
    const stderr = result.stderr;
    defer allocator.free(stderr);

    if (result.timed_out) {
        defer allocator.free(stdout);
        return try std.fmt.allocPrint(allocator, "Error: command timed out after {d}ms", .{timeout_ms});
    }

    // Use exit code from waitWithTimeout (process already waited)
    if (result.exit_code != 0) {
        defer allocator.free(stdout);
        return try std.fmt.allocPrint(allocator, "Exit code: {d}\nStderr: {s}\nStdout: {s}", .{ result.exit_code, stderr, stdout });
    }

    return stdout;
}

/// Check if a command matches an allowed pattern
fn commandMatchesPattern(command: []const u8, pattern: []const u8) bool {
    if (std.mem.endsWith(u8, pattern, "*")) {
        const prefix = pattern[0 .. pattern.len - 1];
        return std.mem.startsWith(u8, command, prefix);
    }
    return std.mem.eql(u8, command, pattern);
}

fn toolFileRead(allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) ![]const u8 {
    // FIX 5: Use shared JSON utility
    const path = try json_utils.extractJsonString(allocator, arguments, "path") orelse
        return try allocator.dupe(u8, "Error: missing 'path' argument.");
    defer allocator.free(path);

    if (cfg.tool_file_read_allowed_paths) |allowed| {
        var is_allowed = false;
        for (allowed) |allowed_prefix| {
            if (std.mem.startsWith(u8, path, allowed_prefix)) {
                is_allowed = true;
                break;
            }
        }
        if (!is_allowed) {
            return try std.fmt.allocPrint(allocator, "Error: path '{s}' not in allowed_paths whitelist.", .{path});
        }
    }

    const file = std.fs.cwd().openFile(path, .{}) catch |err| {
        return std.fmt.allocPrint(allocator, "Error opening file: {}", .{err}) catch "Error opening file.";
    };
    defer file.close();

    // Fork v3.7.1: sniff first bytes FIRST. Old code did readToEndAlloc with
    // a 64KB limit, so every real screenshot (>64KB) died with a leaked
    // error.FileTooBig before the binary guard could even explain itself.
    var hdr: [12]u8 = undefined;
    const hn = file.readAll(&hdr) catch 0;
    if (looksLikeImage(hdr[0..hn])) {
        return try allocator.dupe(u8, "This is an IMAGE file. Call the view_image tool with the same path to actually see it (the picture arrives in the next round).");
    }
    file.seekTo(0) catch {};

    // Fork v3.7.1: the cap TRUNCATES, it does not fail (same policy as exec output).
    var buf = try allocator.alloc(u8, 64 * 1024);
    defer allocator.free(buf);
    const n = try file.readAll(buf);
    const text = if (n == buf.len)
        try std.mem.concat(allocator, u8, &.{ buf[0..n], "\n[file truncated at 64KB — request fewer max_lines or a narrower path]" })
    else
        try allocator.dupe(u8, buf[0..n]);

    // Fork v3.4: binary guard — executables as text are useless noise in the
    // history (and cost tokens).
    const probe = text[0..@min(text.len, 512)];
    var nul: usize = 0;
    for (probe) |b| {
        if (b == 0) nul += 1;
    }
    if (nul > 4) {
        allocator.free(text);
        return try std.fmt.allocPrint(allocator, "Error: '{s}' is a BINARY file (executable/data, not text). If it is an image, call view_image instead.", .{path});
    }

    // Fork v3.3: ANSI/GBK files on XP are invalid UTF-8 for the API
    return encoding.toValidUtf8(allocator, text) catch text;
}

/// Magic-number sniff shared with agent.loadImageFile (inlined here to keep
/// the tools module free of agent imports — agent.zig imports this module).
fn looksLikeImage(h: []const u8) bool {
    if (h.len > 8 and std.mem.eql(u8, h[0..8], "\x89PNG\r\n\x1a\n")) return true;
    if (h.len > 2 and h[0] == 0xFF and h[1] == 0xD8) return true;
    if (h.len > 6 and (std.mem.eql(u8, h[0..6], "GIF87a") or std.mem.eql(u8, h[0..6], "GIF89a"))) return true;
    if (h.len >= 12 and std.mem.startsWith(u8, h[0..4], "RIFF") and std.mem.eql(u8, h[8..12], "WEBP")) return true;
    return false;
}

fn readPathAllowed(path: []const u8, cfg: *config.Config) bool {
    if (cfg.tool_file_read_allowed_paths) |allowed| {
        for (allowed) |prefix| {
            if (std.mem.startsWith(u8, path, prefix)) return true;
        }
        return false;
    }
    return true;
}

/// Fork v3.7.1: view_image — validate only; the agent loop encodes the file
/// and injects it as a follow-up user message (tool results carry text).
fn toolViewImage(allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) ![]const u8 {
    const path = try json_utils.extractJsonString(allocator, arguments, "path") orelse
        return try allocator.dupe(u8, "Error: missing 'path' argument.");
    defer allocator.free(path);
    if (!readPathAllowed(path, cfg)) {
        return try std.fmt.allocPrint(allocator, "Error: path '{s}' not in allowed_paths whitelist.", .{path});
    }
    const file = std.fs.cwd().openFile(path, .{}) catch |err| {
        return std.fmt.allocPrint(allocator, "Error opening file: {}", .{err}) catch "Error opening file.";
    };
    defer file.close();
    var hdr: [12]u8 = undefined;
    const hn = file.readAll(&hdr) catch 0;
    if (!looksLikeImage(hdr[0..hn])) {
        return try std.fmt.allocPrint(allocator, "Error: '{s}' is not a PNG/JPEG/GIF/WebP image.", .{path});
    }
    const size = file.getEndPos() catch 0;
    if (size > 3 * 1024 * 1024) {
        return try std.fmt.allocPrint(allocator, "Error: image is {d}KB, limit is 3MB. Ask the user for a smaller export.", .{size / 1024});
    }
    return try std.mem.concat(allocator, u8, &.{ "IMAGE_OK ", path });
}

fn toolFileWrite(allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) ![]const u8 {
    // FIX 5: Use shared JSON utility
    const path = try json_utils.extractJsonString(allocator, arguments, "path") orelse
        return try allocator.dupe(u8, "Error: missing 'path' argument.");
    defer allocator.free(path);
    
    const content = try json_utils.extractJsonString(allocator, arguments, "content") orelse
        return try allocator.dupe(u8, "Error: missing 'content' argument.");
    defer allocator.free(content);

    if (cfg.tool_file_write_allowed_paths) |allowed| {
        var is_allowed = false;
        for (allowed) |allowed_prefix| {
            if (std.mem.startsWith(u8, path, allowed_prefix)) {
                is_allowed = true;
                break;
            }
        }
        if (!is_allowed) {
            return try std.fmt.allocPrint(allocator, "Error: path '{s}' not in allowed_paths whitelist.", .{path});
        }
    }

    const final = normalizeScriptBytes(allocator, path, content);
    defer if (final.ptr != content.ptr) allocator.free(final);

    const file = std.fs.cwd().createFile(path, .{}) catch |err| {
        return std.fmt.allocPrint(allocator, "Error creating file: {}", .{err}) catch "Error creating file.";
    };
    defer file.close();

    file.writeAll(final) catch |err| {
        return std.fmt.allocPrint(allocator, "Error writing file: {}", .{err}) catch "Error writing file.";
    };

    return try std.fmt.allocPrint(allocator, "Written {d} bytes to {s}", .{ final.len, path });
}

/// v3.7.3: the iron rule (HANDOFF: .ps1 must be UTF-8+BOM+CRLF, .bat CRLF) is
/// enforced HERE so the model cannot get it wrong. Field failure: model wrote
/// finalize.ps1 (UTF-8 no BOM, Chinese comments) -> PowerShell 5.1 parsed it
/// as ANSI -> syntax error mid long-task. Returns an OWNED buffer when it
/// transforms, otherwise the borrowed input (caller compares ptr to free).
fn normalizeScriptBytes(allocator: std.mem.Allocator, path: []const u8, text: []const u8) []const u8 {
    var is_ps1 = false;
    var is_bat = false;
    if (path.len >= 4) {
        const ext = path[path.len - 4 ..];
        is_ps1 = std.ascii.eqlIgnoreCase(ext, ".ps1");
        is_bat = std.ascii.eqlIgnoreCase(ext, ".bat");
    }
    if (!is_bat and path.len >= 4) {
        is_bat = is_bat or std.ascii.eqlIgnoreCase(path[path.len - 4 ..], ".cmd");
    }
    if (!is_ps1 and !is_bat) return text;

    const has_bom = text.len >= 3 and text[0] == 0xEF and text[1] == 0xBB and text[2] == 0xBF;
    var out = std.ArrayList(u8).initCapacity(allocator, text.len + 8) catch return text;
    if (is_ps1 and !has_bom) {
        out.appendSlice(allocator, "\xEF\xBB\xBF") catch {
            out.deinit(allocator);
            return text;
        };
    }
    var i: usize = 0;
    while (i < text.len) {
        const c = text[i];
        if (c == '\r') {
            out.append(allocator, '\r') catch {
                out.deinit(allocator);
                return text;
            };
            out.append(allocator, '\n') catch {
                out.deinit(allocator);
                return text;
            };
            i += 1;
            if (i < text.len and text[i] == '\n') i += 1;
            continue;
        }
        if (c == '\n') {
            out.appendSlice(allocator, "\r\n") catch {
                out.deinit(allocator);
                return text;
            };
            i += 1;
            continue;
        }
        out.append(allocator, c) catch {
            out.deinit(allocator);
            return text;
        };
        i += 1;
    }
    return out.toOwnedSlice(allocator) catch text;
}

fn toolAlert(allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) ![]const u8 {
    _ = cfg;
    // FIX 5: Use shared JSON utility
    const level_owned = try json_utils.extractJsonString(allocator, arguments, "level");
    defer if (level_owned) |l| allocator.free(l);
    const level = level_owned orelse "info";
    
    const message = try json_utils.extractJsonString(allocator, arguments, "message") orelse
        return try allocator.dupe(u8, "Error: missing 'message' argument.");
    defer allocator.free(message);

    const prefix = if (std.mem.eql(u8, level, "critical"))
        "CRITICAL"
    else if (std.mem.eql(u8, level, "warning"))
        "WARNING"
    else
        "INFO";

    std.debug.print("\n[{s}]: {s}\n", .{ prefix, message });

    return try std.fmt.allocPrint(allocator, "Alert sent: [{s}] {s}", .{ level, message });
}

fn toolListDir(allocator: std.mem.Allocator, arguments: []const u8, cfg: *config.Config) ![]const u8 {
    _ = cfg;
    // FIX 5: Use shared JSON utility
    const path = try json_utils.extractJsonString(allocator, arguments, "path") orelse
        return try allocator.dupe(u8, "Error: missing 'path' argument.");
    defer allocator.free(path);

    var dir = std.fs.cwd().openDir(path, .{ .iterate = true }) catch |err| {
        return try std.fmt.allocPrint(allocator, "Error opening directory '{s}': {}", .{ path, err });
    };
    defer dir.close();

    var buf = std.ArrayList(u8).initCapacity(allocator, 0) catch unreachable;
    const writer = buf.writer(allocator);

    try writer.print("Contents of {s}:\n", .{path});

    var iter = dir.iterate();
    while (try iter.next()) |entry| {
        const type_str = switch (entry.kind) {
            .directory => "DIR",
            .file => "FILE",
            else => "OTHER",
        };
        try writer.print("  [{s}] {s}\n", .{ type_str, entry.name });
    }

    return try buf.toOwnedSlice(allocator);
}

fn toolSystemInfo(allocator: std.mem.Allocator, _: []const u8, cfg: *config.Config) ![]const u8 {
    _ = cfg;
    var buf = std.ArrayList(u8).initCapacity(allocator, 0) catch unreachable;
    const writer = buf.writer(allocator);

    try writer.writeAll("System Information:\n");

    if (builtin.os.tag == .windows) {
        try writer.writeAll("  OS: Windows\n");
        try writer.print("  Arch: {s}\n", .{@tagName(builtin.cpu.arch)});
    } else {
        if (std.posix.uname()) |uname| {
            try writer.print("  OS: {s}\n", .{std.mem.sliceTo(&uname.sysname, 0)});
            try writer.print("  Hostname: {s}\n", .{std.mem.sliceTo(&uname.nodename, 0)});
            try writer.print("  Kernel: {s}\n", .{std.mem.sliceTo(&uname.release, 0)});
            try writer.print("  Arch: {s}\n", .{std.mem.sliceTo(&uname.machine, 0)});
        } else |_| {
            try writer.writeAll("  OS: unknown\n");
        }
    }

    return try buf.toOwnedSlice(allocator);
}

test "normalizeScriptBytes enforces the encoding iron rule" {
    const alloc = std.testing.allocator;
    // .ps1: BOM added + LF folded to CRLF
    const a = normalizeScriptBytes(alloc, "D:\\x\\finaLize.PS1", "a\nb");
    try std.testing.expectEqualStrings("\xEF\xBB\xBFa\r\nb", a);
    alloc.free(a);
    // .ps1 with BOM already: exactly one BOM survives
    const b = normalizeScriptBytes(alloc, "d:/a/x.ps1", "\xEF\xBB\xBFhi");
    try std.testing.expectEqualStrings("\xEF\xBB\xBFhi", b);
    alloc.free(b);
    // .bat: CRLF but NO BOM
    const c = normalizeScriptBytes(alloc, "E:\\PLC\\m.bat", "r\nl");
    try std.testing.expectEqualStrings("r\r\nl", c);
    alloc.free(c);
    // .cmd folded too
    const d = normalizeScriptBytes(alloc, "w.cmd", "p\nq");
    try std.testing.expectEqualStrings("p\r\nq", d);
    alloc.free(d);
    // plain text untouched (same bytes, borrowed - must NOT free)
    const e = normalizeScriptBytes(alloc, "notes.txt", "x\ny");
    try std.testing.expectEqualStrings("x\ny", e);
}

test "looksLikeImage sniffs four formats" {
    try std.testing.expect(looksLikeImage("\x89PNG\r\n\x1a\nxxxx"));
    try std.testing.expect(looksLikeImage("\xFF\xD8\xFF\xE0...."));
    try std.testing.expect(looksLikeImage("GIF89a......"));
    try std.testing.expect(looksLikeImage("RIFFxxxxWEBPxxxx"));
    try std.testing.expect(!looksLikeImage("MZ........")); // PE exe
    try std.testing.expect(!looksLikeImage("hello worl")); // text
    try std.testing.expect(!looksLikeImage("")); // empty read
}

test "tool registry init" {
    var gpa = std.heap.GeneralPurposeAllocator(.{}){};
    defer _ = gpa.deinit();
    var cfg = config.Config.defaults(gpa.allocator());
    defer cfg.deinit();
    var reg = ToolRegistry.init(gpa.allocator(), &cfg);
    defer reg.deinit();
    try reg.registerBuiltins();
    try std.testing.expect(reg.tools.items.len >= 2);
}

test "command matches pattern" {
    try std.testing.expect(commandMatchesPattern("df -h", "df -h"));
    try std.testing.expect(commandMatchesPattern("systemctl status nginx", "systemctl status *"));
    try std.testing.expect(!commandMatchesPattern("rm -rf /", "df -h"));
}
