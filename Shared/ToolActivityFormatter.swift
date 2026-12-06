import Foundation

/// Translates raw T3/MCP tool codes (e.g. `t3-code.t3_thread_wait`, `mcp__t3-code__delegate_task`)
/// into human-readable present/past/failed activity labels and native SF Symbols, matching T3 Code for iOS.
enum ToolActivityFormatter {
    struct FormattedTool: Equatable, Sendable {
        let icon: String
        let label: String
        let isMonospace: Bool
    }

    private struct ToolSpec {
        let running: String
        let completed: String
        let failed: String
        let icon: String

        init(_ running: String, _ completed: String, _ detail: String, icon: String = "bolt.horizontal.circle") {
            self.running = "\(running) \(detail)"
            self.completed = "\(completed) \(detail)"
            self.failed = "Failed to \(running.lowercased()) \(detail)"
            self.icon = icon
        }
    }

    private static let t3ServerAliases: Set<String> = [
        "t3-code", "t3_code", "t3code", "t3-code-direct", "t3_code_direct",
    ]

    private static let t3Specs: [String: ToolSpec] = [
        // Threads & orchestration
        "create_threads": ToolSpec("Creating", "Created", "threads", icon: "plus.bubble"),
        "t3_thread_start": ToolSpec("Starting", "Started", "a thread", icon: "plus.bubble"),
        "t3_thread_launch": ToolSpec("Launching", "Launched", "a project thread", icon: "plus.bubble"),
        "t3_thread_list": ToolSpec("Listing", "Listed", "threads", icon: "list.bullet"),
        "t3_thread_read": ToolSpec("Reading", "Read", "a thread", icon: "bubble.left.and.text.bubble.right"),
        "t3_thread_send": ToolSpec("Sending", "Sent", "to a thread", icon: "paperplane"),
        "t3_thread_wait": ToolSpec("Waiting", "Waited", "for a thread", icon: "clock"),
        "t3_thread_interrupt": ToolSpec("Interrupting", "Interrupted", "a thread", icon: "stop.circle"),
        "t3_thread_search": ToolSpec("Searching", "Searched", "threads", icon: "magnifyingglass"),
        "t3_thread_organize": ToolSpec("Organizing", "Organized", "a thread", icon: "tray"),
        "t3_thread_update": ToolSpec("Updating", "Updated", "thread details", icon: "pencil"),
        "t3_thread_configure": ToolSpec("Updating", "Updated", "thread model settings", icon: "slider.horizontal.3"),
        "t3_thread_configuration": ToolSpec("Reading", "Read", "thread configuration", icon: "slider.horizontal.3"),
        "t3_thread_transfer": ToolSpec("Transferring", "Transferred", "thread context", icon: "arrow.triangle.branch"),
        "t3_thread_fork": ToolSpec("Forking", "Forked", "this thread", icon: "arrow.triangle.branch"),
        "t3_thread_merge_back": ToolSpec("Merging", "Merged", "thread context", icon: "arrow.triangle.merge"),
        "t3_workflow": ToolSpec("Running", "Ran", "a workflow", icon: "flowchart"),
        "t3_workflow_stop": ToolSpec("Stopping", "Stopped", "a workflow", icon: "stop.circle"),
        "t3_background_wait": ToolSpec("Waiting", "Updated", "background tasks", icon: "clock"),
        "t3_submit_output": ToolSpec("Submitting", "Submitted", "the result", icon: "checkmark.circle"),
        "send_to_user": ToolSpec("Sending", "Sent", "a message", icon: "paperplane"),

        // Delegation & schedules
        "orchestrator_capabilities": ToolSpec("Checking", "Checked", "available models", icon: "cpu"),
        "delegate_task": ToolSpec("Delegating", "Delegated", "a child task", icon: "person.2"),
        "task_status": ToolSpec("Checking", "Checked", "delegated task", icon: "person.2"),
        "task_cancel": ToolSpec("Canceling", "Canceled", "delegated task", icon: "xmark.circle"),
        "schedule_task": ToolSpec("Scheduling", "Scheduled", "a task", icon: "calendar.badge.clock"),
        "list_scheduled_tasks": ToolSpec("Listing", "Listed", "scheduled tasks", icon: "calendar"),
        "update_scheduled_task": ToolSpec("Updating", "Updated", "a scheduled task", icon: "calendar"),
        "delete_scheduled_task": ToolSpec("Deleting", "Deleted", "a scheduled task", icon: "calendar.badge.minus"),
        "run_scheduled_task_now": ToolSpec("Running", "Started", "a scheduled task", icon: "play.circle"),

        // Queue, questions & secrets
        "t3_queue": ToolSpec("Managing", "Managed", "queued messages", icon: "text.line.first.and.arrowtriangle.forward"),
        "t3_pending_request": ToolSpec("Handling", "Handled", "pending questions", icon: "questionmark.bubble"),
        "request_secret": ToolSpec("Asking for", "Asked for", "a secret", icon: "key"),

        // Worktrees, projects & environments
        "t3_worktree_handoff": ToolSpec("Handing off", "Handed off", "to a git worktree", icon: "arrow.triangle.branch"),
        "t3_worktree_status": ToolSpec("Checking", "Checked", "worktree status", icon: "arrow.triangle.branch"),
        "t3_worktree_list": ToolSpec("Listing", "Listed", "workspace branches", icon: "arrow.triangle.branch"),
        "t3_project_list": ToolSpec("Listing", "Listed", "projects", icon: "folder"),
        "t3_project_read": ToolSpec("Reading", "Read", "a project", icon: "folder"),
        "t3_project_create": ToolSpec("Creating", "Created", "a project", icon: "folder.badge.plus"),
        "t3_project_update": ToolSpec("Updating", "Updated", "a project", icon: "folder"),
        "t3_project_delete": ToolSpec("Deleting", "Deleted", "a project", icon: "trash"),
        "t3_project_clone": ToolSpec("Cloning", "Cloned", "a repository", icon: "arrow.down.circle"),
        "t3_environment_read": ToolSpec("Reading", "Read", "environment settings", icon: "desktopcomputer"),
        "t3_environment_links": ToolSpec("Listing", "Listed", "linked environments", icon: "link"),
        "t3_environment_link": ToolSpec("Linking", "Linked", "an environment", icon: "link"),
        "t3_environment_unlink": ToolSpec("Unlinking", "Unlinked", "an environment", icon: "link"),
        "t3_environment_preferences_update": ToolSpec("Updating", "Updated", "environment settings", icon: "gearshape"),
        "t3_theme_read": ToolSpec("Reading", "Read", "themes", icon: "paintbrush"),
        "t3_theme_set": ToolSpec("Updating", "Updated", "the theme", icon: "paintbrush"),

        // Pull requests & issues
        "link_pull_request": ToolSpec("Linking", "Linked", "a pull request", icon: "arrow.triangle.pull"),
        "link_pull_requests": ToolSpec("Linking", "Linked", "pull requests", icon: "arrow.triangle.pull"),
        "unlink_pull_request": ToolSpec("Unlinking", "Unlinked", "a pull request", icon: "arrow.triangle.pull"),
        "list_thread_pull_requests": ToolSpec("Checking", "Checked", "linked pull requests", icon: "arrow.triangle.pull"),
        "watch_pull_request": ToolSpec("Watching", "Watching", "a pull request", icon: "eye"),
        "unwatch_pull_request": ToolSpec("Unwatching", "Stopped watching", "a pull request", icon: "eye.slash"),
        "write_pull_request_guides": ToolSpec("Writing", "Started writing", "review guides", icon: "doc.text"),
        "read_pull_request_guide": ToolSpec("Reading", "Read", "a review guide", icon: "doc.text"),
        "pull_request_read": ToolSpec("Reading", "Read", "a pull request", icon: "arrow.triangle.pull"),
        "pull_request_list": ToolSpec("Listing", "Listed", "pull requests", icon: "arrow.triangle.pull"),
        "pull_request_create": ToolSpec("Opening", "Opened", "a pull request", icon: "arrow.triangle.pull"),
        "pull_request_update": ToolSpec("Updating", "Updated", "a pull request", icon: "arrow.triangle.pull"),
        "pull_request_respond": ToolSpec("Responding", "Responded", "on a pull request", icon: "arrow.triangle.pull"),
        "pull_request_review": ToolSpec("Reviewing", "Reviewed", "a pull request", icon: "arrow.triangle.pull"),
        "pull_request_merge": ToolSpec("Merging", "Merged", "a pull request", icon: "arrow.triangle.merge"),
        "ci_logs": ToolSpec("Reading", "Read", "CI logs", icon: "doc.plaintext"),
        "ci_rerun": ToolSpec("Re-running", "Re-ran", "CI checks", icon: "arrow.clockwise"),
        "list_issues": ToolSpec("Listing", "Listed", "issues", icon: "exclamationmark.circle"),
        "read_issue": ToolSpec("Reading", "Read", "an issue", icon: "exclamationmark.circle"),
        "create_issue": ToolSpec("Filing", "Filed", "an issue", icon: "exclamationmark.circle"),
        "comment_on_issue": ToolSpec("Commenting on", "Commented on", "an issue", icon: "text.bubble"),
        "set_issue_state": ToolSpec("Updating", "Updated", "an issue's state", icon: "exclamationmark.circle"),
        "link_issue": ToolSpec("Linking", "Linked", "an issue", icon: "link"),
        "unlink_issue": ToolSpec("Unlinking", "Unlinked", "an issue", icon: "link"),
        "list_thread_issues": ToolSpec("Checking", "Checked", "linked issues", icon: "exclamationmark.circle"),

        // Browser, device & visuals
        "preview_status": ToolSpec("Checking", "Checked", "preview browser", icon: "globe"),
        "preview_open": ToolSpec("Opening", "Opened", "preview browser", icon: "globe"),
        "preview_navigate": ToolSpec("Navigating", "Navigated", "preview browser", icon: "globe"),
        "preview_snapshot": ToolSpec("Snapshotting", "Snapshotted", "preview page", icon: "camera"),
        "preview_act": ToolSpec("Interacting with", "Used", "preview browser", icon: "hand.tap"),
        "preview_click": ToolSpec("Clicking", "Clicked", "in preview browser", icon: "hand.tap"),
        "preview_type": ToolSpec("Typing", "Typed", "in preview browser", icon: "keyboard"),
        "preview_evaluate": ToolSpec("Evaluating", "Evaluated", "script in browser", icon: "chevron.left.forwardslash.chevron.right"),
        "preview_wait_for": ToolSpec("Waiting", "Waited", "for preview page", icon: "clock"),
        "t3_preview_list": ToolSpec("Listing", "Listed", "preview tabs", icon: "globe"),
        "t3_preview_close": ToolSpec("Closing", "Closed", "a preview tab", icon: "xmark.circle"),
        "device_list": ToolSpec("Listing", "Listed", "simulators", icon: "iphone"),
        "device_open": ToolSpec("Opening", "Opened", "a simulator", icon: "iphone"),
        "device_screenshot": ToolSpec("Screenshotting", "Screenshotted", "the simulator", icon: "camera"),
        "device_close": ToolSpec("Closing", "Closed", "a simulator", icon: "iphone"),
        "html_preview": ToolSpec("Previewing", "Previewed", "an HTML visual", icon: "photo"),
        "html_render": ToolSpec("Rendering", "Rendered", "an HTML visual", icon: "photo"),

        // Common built-in agent tools
        "read_file": ToolSpec("Reading", "Read", "a file", icon: "doc.text"),
        "edit_file": ToolSpec("Editing", "Edited", "a file", icon: "doc.badge.gearshape"),
        "write_file": ToolSpec("Writing", "Wrote", "a file", icon: "doc.badge.plus"),
        "run_command": ToolSpec("Running", "Ran", "a command", icon: "terminal"),
        "search_web": ToolSpec("Searching", "Searched", "the web", icon: "globe"),
        "invoke_subagent": ToolSpec("Running", "Ran", "a subagent", icon: "person.2"),
        "get_skill": ToolSpec("Loading", "Loaded", "a skill", icon: "book"),
    ]

    static func formatDynamicTool(
        toolName: String?,
        title: String?,
        status: String?,
        toolIcon: String?
    ) -> FormattedTool {
        let isRunning = (status == "in_progress" || status == "running" || status == "pending")
        let isFailed = (status == "failed")

        // 1. Check if toolName or title matches a known T3 / standard tool code.
        let candidates = [toolName, title].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        for candidate in candidates {
            if let key = extractKnownToolKey(from: candidate), let spec = t3Specs[key] {
                let text = isFailed ? spec.failed : (isRunning ? spec.running : spec.completed)
                return FormattedTool(
                    icon: iconOverride(toolIcon) ?? spec.icon,
                    label: text,
                    isMonospace: false
                )
            }
        }

        // 2. If the server already sent a clean human-readable title (contains spaces, not a dot/underscore code), use it.
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !title.isEmpty,
           !looksLikeRawToolCode(title) {
            return FormattedTool(
                icon: iconOverride(toolIcon) ?? "wrench.and.screwdriver",
                label: String(title.prefix(64)),
                isMonospace: false
            )
        }

        // 3. Humanize any other MCP tool code (e.g. `my-mcp.fetch_records` -> `Fetch records`).
        if let raw = candidates.first {
            return FormattedTool(
                icon: iconOverride(toolIcon) ?? "wrench.and.screwdriver",
                label: humanizeToolCode(raw),
                isMonospace: false
            )
        }

        return FormattedTool(
            icon: iconOverride(toolIcon) ?? "wrench.and.screwdriver",
            label: isRunning ? "Running tool" : "Ran tool",
            isMonospace: false
        )
    }

    static func extractKnownToolKey(from raw: String) -> String? {
        let trimmed = raw
            .replacingOccurrences(of: #"\s+(?:complete|completed)\s*$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Direct match (e.g. "t3_thread_wait")
        let lower = trimmed.lowercased()
        if t3Specs[lower] != nil { return lower }

        // mcp__<server>__<tool>
        if lower.hasPrefix("mcp__") {
            let parts = lower.dropFirst(5).components(separatedBy: "__")
            if parts.count >= 2 {
                let tool = parts.dropFirst().joined(separator: "_")
                if t3Specs[tool] != nil { return tool }
            }
        }

        // <server>.<tool> or <server>:<tool> or <server>/<tool> (e.g. "t3-code.t3_thread_wait")
        for sep in [".", ":", "/"] {
            if let idx = lower.lastIndex(of: Character(sep)) {
                let server = String(lower[..<idx])
                let tool = String(lower[lower.index(after: idx)...])
                if t3ServerAliases.contains(server) || t3Specs[tool] != nil {
                    if t3Specs[tool] != nil { return tool }
                }
            }
        }
        return nil
    }

    static func looksLikeRawToolCode(_ value: String) -> Bool {
        if value.contains(" ") { return false }
        return value.contains("_") || value.contains(".") || value.contains(":")
    }

    static func humanizeToolCode(_ raw: String) -> String {
        var name = raw
        if name.lowercased().hasPrefix("mcp__") {
            let parts = name.dropFirst(5).components(separatedBy: "__")
            if parts.count >= 2 {
                name = parts.dropFirst().joined(separator: " ")
            }
        } else if let idx = name.lastIndex(where: { $0 == "." || $0 == ":" || $0 == "/" }) {
            name = String(name[name.index(after: idx)...])
        }
        if name.lowercased().hasPrefix("t3_") {
            name = String(name.dropFirst(3))
        }
        let words = name
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map(String.init)
        guard !words.isEmpty else { return raw }
        let joined = words.joined(separator: " ")
        return joined.prefix(1).uppercased() + joined.dropFirst()
    }

    private static func iconOverride(_ toolIcon: String?) -> String? {
        switch toolIcon {
        case "browser": return "globe"
        case "device": return "iphone"
        case "pull-request": return "arrow.triangle.pull"
        case "computer": return "desktopcomputer"
        default: return nil
        }
    }
}
