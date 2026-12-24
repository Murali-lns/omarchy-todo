#!/usr/bin/env python3
"""Local, private task storage for the Omarchy Todo plugin."""

from __future__ import annotations

import argparse
import fcntl
import json
import os
import sys
import tempfile
import uuid
from contextlib import contextmanager
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

# The overlay buffers the helper's whole reply, so both the file read and the
# reply are capped here, at the producer.
MAX_STORE_BYTES = 4 * 1024 * 1024
MAX_REPLY_BYTES = 4 * 1024 * 1024
# Titles arrive on stdin, never argv: argv is readable by every local account
# through the process table, while the pipe is private to the overlay.
MAX_TITLE_INPUT_BYTES = 4096


class TaskStore:
    def __init__(self, data_dir: Path):
        self.data_dir = Path(data_dir)
        self.path = self.data_dir / "tasks.json"
        self.lock_path = self.data_dir / ".tasks.lock"

    @contextmanager
    def _exclusive_lock(self):
        self.data_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(self.lock_path, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            os.fchmod(fd, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX)
            yield
        finally:
            fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)

    def _load(self) -> dict[str, Any]:
        if not self.path.exists():
            return {"version": 1, "tasks": []}
        with self.path.open("rb") as handle:
            raw = handle.read(MAX_STORE_BYTES + 1)
        if len(raw) > MAX_STORE_BYTES:
            raise ValueError("Task database is larger than 4 MiB; refusing to load it")
        data = json.loads(raw.decode("utf-8"))
        if data.get("version") != 1 or not isinstance(data.get("tasks"), list):
            raise ValueError("Unsupported task database format")
        return data

    def _save(self, data: dict[str, Any]) -> None:
        self.data_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd, name = tempfile.mkstemp(prefix=".tasks.", suffix=".json", dir=self.data_dir)
        try:
            os.fchmod(fd, 0o600)
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(data, handle, indent=2, sort_keys=True, ensure_ascii=False)
                handle.write("\n")
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(name, self.path)
        finally:
            if os.path.exists(name):
                os.unlink(name)

    @staticmethod
    def _validate_fields(title: str, due: str, reminder_minutes: int | None) -> tuple[str, str, int | None]:
        clean_title = str(title or "").strip()
        if not clean_title:
            raise ValueError("Task title is required")
        if len(clean_title) > 300:
            raise ValueError("Task title must be 300 characters or fewer")

        clean_due = str(due or "").strip()
        if clean_due:
            try:
                TaskStore._parse_due(clean_due)
            except (TypeError, ValueError) as exc:
                raise ValueError("Due date must use YYYY-MM-DDTHH:MM") from exc

        clean_reminder = reminder_minutes
        if clean_reminder is not None:
            if not clean_due:
                raise ValueError("A reminder requires a due date")
            if isinstance(clean_reminder, bool) or not isinstance(clean_reminder, int) or not 0 <= clean_reminder <= 525600:
                raise ValueError("Reminder minutes must be between 0 and 525600")
        return clean_title, clean_due, clean_reminder

    def add(self, title: str, due: str, reminder_minutes: int | None, priority: int = 4) -> dict[str, Any]:
        clean_title, clean_due, clean_reminder = self._validate_fields(title, due, reminder_minutes)
        clean_priority = self._validate_priority(priority)
        task = {
            "id": str(uuid.uuid4()),
            "title": clean_title,
            "due": clean_due,
            "reminder_minutes": clean_reminder,
            "priority": clean_priority,
            "completed": False,
            "created_at": datetime.now().astimezone().isoformat(timespec="seconds"),
            "reminded_at": None,
        }
        with self._exclusive_lock():
            data = self._load()
            data["tasks"].append(task)
            self._save(data)
        return task

    @staticmethod
    def _parse_due(value: str) -> datetime | None:
        text = str(value or "").strip()
        if not text:
            return None
        due = datetime.fromisoformat(text)
        if due.tzinfo is None:
            due = due.replace(tzinfo=datetime.now().astimezone().tzinfo)
        return due

    @staticmethod
    def _validate_priority(value: Any) -> int:
        if isinstance(value, bool) or not isinstance(value, int) or value not in (1, 2, 3, 4):
            raise ValueError("Priority must be 1, 2, 3, or 4")
        return value

    @staticmethod
    def _shown(task: dict[str, Any]) -> dict[str, Any]:
        shown = dict(task)
        raw = shown.get("priority", 4)
        shown["priority"] = raw if raw in (1, 2, 3, 4) else 4
        return shown

    @staticmethod
    def _sort_key(task: dict[str, Any]) -> tuple[int, float]:
        due = TaskStore._parse_due(task.get("due", ""))
        return (1, float("inf")) if due is None else (0, due.timestamp())

    def snapshot(self, now: datetime | None = None) -> dict[str, Any]:
        current = now or datetime.now().astimezone()
        if current.tzinfo is None:
            current = current.replace(tzinfo=datetime.now().astimezone().tzinfo)

        remaining: list[dict[str, Any]] = []
        upcoming: list[dict[str, Any]] = []
        completed: list[dict[str, Any]] = []
        for task in self._load()["tasks"]:
            shown = self._shown(task)
            if task.get("completed", False):
                completed.append(shown)
                continue
            due = self._parse_due(task.get("due", ""))
            target = upcoming if due is not None and due.astimezone(current.tzinfo).date() > current.date() else remaining
            target.append(shown)

        remaining.sort(key=self._sort_key)
        upcoming.sort(key=self._sort_key)
        completed.sort(key=lambda task: str(task.get("completed_at") or ""), reverse=True)
        return {
            "ok": True,
            "count": len(remaining) + len(upcoming),
            "remaining": remaining,
            "upcoming": upcoming,
            "completed": completed,
        }

    def due_counts(self, now: datetime | None = None) -> dict[str, int]:
        """What the bar's dot means: already late, and still to come today."""
        current = now or datetime.now().astimezone()
        if current.tzinfo is None:
            current = current.replace(tzinfo=datetime.now().astimezone().tzinfo)
        overdue = today = 0
        for task in self._load()["tasks"]:
            due = None if task.get("completed", False) else self._parse_due(task.get("due", ""))
            if due is None:
                continue
            if due < current:
                overdue += 1
            elif due.astimezone(current.tzinfo).date() == current.date():
                today += 1
        return {"overdue": overdue, "today": today}

    def claim_due_reminders(self, now: datetime | None = None) -> list[dict[str, Any]]:
        current = now or datetime.now().astimezone()
        if current.tzinfo is None:
            current = current.replace(tzinfo=datetime.now().astimezone().tzinfo)
        with self._exclusive_lock():
            data = self._load()
            events: list[dict[str, Any]] = []
            for task in data["tasks"]:
                if task.get("completed", False) or task.get("reminded_at"):
                    continue
                due = self._parse_due(task.get("due", ""))
                reminder = task.get("reminder_minutes")
                if due is None or reminder is None:
                    continue
                threshold = due - timedelta(minutes=int(reminder))
                if current >= threshold:
                    task["reminded_at"] = current.isoformat(timespec="seconds")
                    events.append({"id": task["id"], "title": task["title"], "due": task["due"]})
            if events:
                self._save(data)
        return events

    def complete(self, task_id: str) -> dict[str, Any]:
        with self._exclusive_lock():
            data = self._load()
            for task in data["tasks"]:
                if task.get("id") == task_id:
                    task["completed"] = True
                    task["completed_at"] = datetime.now().astimezone().isoformat(timespec="seconds")
                    self._save(data)
                    return task
        raise ValueError("Task not found")

    def uncomplete(self, task_id: str) -> dict[str, Any]:
        with self._exclusive_lock():
            data = self._load()
            for task in data["tasks"]:
                if task.get("id") == task_id:
                    task["completed"] = False
                    task["completed_at"] = None
                    self._save(data)
                    return self._shown(task)
        raise ValueError("Task not found")

    def set_priority(self, task_id: str, priority: int) -> dict[str, Any]:
        clean_priority = self._validate_priority(priority)
        with self._exclusive_lock():
            data = self._load()
            for task in data["tasks"]:
                if task.get("id") == task_id:
                    task["priority"] = clean_priority
                    task["updated_at"] = datetime.now().astimezone().isoformat(timespec="seconds")
                    self._save(data)
                    return self._shown(task)
        raise ValueError("Task not found")

    def update(self, task_id: str, title: str, due: str, reminder_minutes: int | None, priority: int | None = None) -> dict[str, Any]:
        clean_title, next_due, clean_reminder = self._validate_fields(title, due, reminder_minutes)
        clean_priority = self._validate_priority(priority) if priority is not None else None
        with self._exclusive_lock():
            data = self._load()
            for task in data["tasks"]:
                if task.get("id") == task_id:
                    if task.get("due") != next_due or task.get("reminder_minutes") != clean_reminder:
                        task["reminded_at"] = None
                    task["title"] = clean_title
                    task["due"] = next_due
                    task["reminder_minutes"] = clean_reminder
                    if clean_priority is not None:
                        task["priority"] = clean_priority
                    task["updated_at"] = datetime.now().astimezone().isoformat(timespec="seconds")
                    self._save(data)
                    return self._shown(task)
        raise ValueError("Task not found")

    def delete(self, task_id: str) -> dict[str, Any]:
        with self._exclusive_lock():
            data = self._load()
            for index, task in enumerate(data["tasks"]):
                if task.get("id") == task_id:
                    removed = data["tasks"].pop(index)
                    self._save(data)
                    return removed
        raise ValueError("Task not found")


def default_data_dir() -> Path:
    """~/.local/state/omarchy/todo unless overridden, matching the other
    Omarchy user-state locations; the store never leaves this machine."""
    override = os.environ.get("OMARCHY_TODO_DATA_DIR", "").strip()
    if override:
        return Path(override).expanduser()
    xdg_state = os.environ.get("XDG_STATE_HOME", "").strip()
    base = Path(xdg_state).expanduser() if xdg_state else Path.home() / ".local" / "state"
    return base / "omarchy" / "todo"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Private task store for the Omarchy Todo plugin")
    subparsers = parser.add_subparsers(dest="command", required=True)
    subparsers.add_parser("list")
    subparsers.add_parser("poll")

    def add_fields(command_parser: argparse.ArgumentParser, default_priority: int | None = 4) -> None:
        command_parser.add_argument("--due", default="")
        command_parser.add_argument("--reminder-minutes", type=int, default=None)
        command_parser.add_argument("--priority", type=int, default=default_priority)

    add_parser = subparsers.add_parser("add")
    add_fields(add_parser, default_priority=4)
    update_parser = subparsers.add_parser("update")
    update_parser.add_argument("task_id")
    add_fields(update_parser, default_priority=None)
    subparsers.add_parser("complete").add_argument("task_id")
    subparsers.add_parser("uncomplete").add_argument("task_id")
    priority_parser = subparsers.add_parser("priority")
    priority_parser.add_argument("task_id")
    priority_parser.add_argument("--level", type=int, required=True)
    subparsers.add_parser("delete").add_argument("task_id")
    return parser


def read_title(stream) -> str:
    raw = stream.readline(MAX_TITLE_INPUT_BYTES + 1)
    if len(raw) > MAX_TITLE_INPUT_BYTES:
        raise ValueError("Task title is too long")
    return raw.decode("utf-8").rstrip("\r\n")


def main(argv: list[str] | None = None, stdin=None) -> int:
    args = build_parser().parse_args(argv)
    store = TaskStore(default_data_dir())
    try:
        if args.command in ("add", "update"):
            args.title = read_title(stdin if stdin is not None else sys.stdin.buffer)
        if args.command == "list":
            result = store.snapshot()
        elif args.command == "poll":
            events = store.claim_due_reminders()
            result = {"ok": True, "events": events, "count": store.snapshot()["count"], **store.due_counts()}
        elif args.command == "add":
            result = {"ok": True, "task": store.add(args.title, args.due, args.reminder_minutes, args.priority)}
        elif args.command == "update":
            result = {"ok": True, "task": store.update(args.task_id, args.title, args.due, args.reminder_minutes, args.priority)}
        elif args.command == "complete":
            result = {"ok": True, "task": store.complete(args.task_id)}
        elif args.command == "uncomplete":
            result = {"ok": True, "task": store.uncomplete(args.task_id)}
        elif args.command == "priority":
            result = {"ok": True, "task": store.set_priority(args.task_id, args.level)}
        elif args.command == "delete":
            result = {"ok": True, "task": store.delete(args.task_id)}
        else:
            print(json.dumps({"ok": False, "error": "Unknown command"}, ensure_ascii=False))
            return 2
    except (OSError, ValueError, UnicodeDecodeError, json.JSONDecodeError) as exc:
        print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        return 2

    reply = json.dumps(result, ensure_ascii=False, separators=(",", ":"))
    if len(reply.encode("utf-8")) > MAX_REPLY_BYTES:
        print(json.dumps({"ok": False, "error": "Reply too large"}))
        return 2
    print(reply)
    return 0


if __name__ == "__main__":
    sys.exit(main())
