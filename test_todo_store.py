import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import threading
import unittest
from datetime import datetime, timezone
from pathlib import Path


MODULE_PATH = Path(__file__).resolve().parent / "bin" / "todo_store.py"
spec = importlib.util.spec_from_file_location("todo_store", MODULE_PATH)
todo_store = importlib.util.module_from_spec(spec)
assert spec and spec.loader
spec.loader.exec_module(todo_store)


class BoundaryTests(unittest.TestCase):
    def test_oversized_store_is_refused_without_parsing(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            store.path.parent.mkdir(parents=True, exist_ok=True)
            store.path.write_bytes(b" " * (todo_store.MAX_STORE_BYTES + 1))
            with self.assertRaisesRegex(ValueError, "larger than 4 MiB"):
                store.snapshot()

    def test_every_helper_process_is_isolated_and_deadlined(self):
        root = MODULE_PATH.parent.parent
        for name in ("Service.qml", "TodoOverlay.qml"):
            text = (root / name).read_text(encoding="utf-8")
            processes = text.count("  Process {")
            self.assertGreater(processes, 0, name)
            self.assertEqual(text.count("clearEnvironment: true"), processes, name)
            self.assertEqual(text.count("environment: root.childEnv"), processes, name)
            self.assertEqual(text.count("onTriggered:") >= processes, True, name)
            self.assertNotIn('Quickshell.env("OMARCHY_PATH")', text, name)
            self.assertNotIn("root.python, root.storeScript", text, name)


class TaskStoreTests(unittest.TestCase):
    def test_add_and_list_active_task(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            created = store.add("Write weekly report", "", None)
            snapshot = store.snapshot()

            self.assertEqual(created["title"], "Write weekly report")
            self.assertEqual(snapshot["count"], 1)
            self.assertEqual([task["title"] for task in snapshot["remaining"]], ["Write weekly report"])
            self.assertEqual(snapshot["upcoming"], [])

    def test_due_counts_drive_the_bar_dot(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            now = datetime(2026, 9, 21, 12, 0, tzinfo=timezone.utc)
            store.add("Undated", "", None)
            store.add("Late", "2026-09-20T09:00:00+00:00", None)
            store.add("Late this morning", "2026-09-21T09:00:00+00:00", None)
            store.add("Tonight", "2026-09-21T18:00:00+00:00", None)
            store.add("Next week", "2026-09-28T09:00:00+00:00", None)
            finished = store.add("Late but done", "2026-09-19T09:00:00+00:00", None)
            store.complete(finished["id"])
            self.assertEqual(store.due_counts(now), {"overdue": 2, "today": 1})

    def test_snapshot_splits_remaining_and_upcoming(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            store.add("Undated", "", None)
            store.add("Overdue", "2026-09-20T09:00:00+00:00", 60)
            store.add("Today", "2026-09-21T18:00:00+00:00", 60)
            store.add("Future", "2026-09-22T08:00:00+00:00", 60)

            snapshot = store.snapshot(datetime(2026, 9, 21, 12, 0, tzinfo=timezone.utc))

            self.assertEqual([task["title"] for task in snapshot["remaining"]], ["Overdue", "Today", "Undated"])
            self.assertEqual([task["title"] for task in snapshot["upcoming"]], ["Future"])

    def test_reminder_is_claimed_once_at_the_configured_lead_time(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            store.add("Join call", "2026-09-21T13:00:00+00:00", 60)

            early = store.claim_due_reminders(datetime(2026, 9, 21, 11, 59, tzinfo=timezone.utc))
            due = store.claim_due_reminders(datetime(2026, 9, 21, 12, 0, tzinfo=timezone.utc))
            repeated = store.claim_due_reminders(datetime(2026, 9, 21, 12, 1, tzinfo=timezone.utc))

            self.assertEqual(early, [])
            self.assertEqual([event["title"] for event in due], ["Join call"])
            self.assertEqual(repeated, [])

    def test_complete_hides_task_from_active_lists(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            task = store.add("Ship plugin", "", None)

            store.complete(task["id"])
            snapshot = store.snapshot()

            self.assertEqual(snapshot["count"], 0)
            self.assertEqual([item["title"] for item in snapshot["completed"]], ["Ship plugin"])
            self.assertTrue(snapshot["completed"][0]["completed_at"])

    def test_uncomplete_restores_task_and_priority_round_trips(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            task = store.add("Ship plugin", "", None, 1)
            store.complete(task["id"])

            restored = store.uncomplete(task["id"])
            snapshot = store.snapshot()

            self.assertFalse(restored["completed"])
            self.assertIsNone(restored["completed_at"])
            self.assertEqual(snapshot["count"], 1)
            self.assertEqual(snapshot["completed"], [])
            self.assertEqual(snapshot["remaining"][0]["priority"], 1)

            updated = store.set_priority(task["id"], 2)
            self.assertEqual(updated["priority"], 2)
            with self.assertRaisesRegex(ValueError, "Priority"):
                store.set_priority(task["id"], 5)

    def test_missing_priority_reads_as_four(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            store.add("Legacy", "", None)
            data = store._load()
            del data["tasks"][0]["priority"]
            store._save(data)

            self.assertEqual(store.snapshot()["remaining"][0]["priority"], 4)

    def test_update_changes_fields_and_rearms_reminder(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            task = store.add("Join call", "2026-09-21T13:00:00+00:00", 60)
            store.claim_due_reminders(datetime(2026, 9, 21, 12, 0, tzinfo=timezone.utc))

            updated = store.update(task["id"], "Join client call", "2026-09-21T14:00:00+00:00", 30)
            claimed = store.claim_due_reminders(datetime(2026, 9, 21, 13, 30, tzinfo=timezone.utc))

            self.assertEqual(updated["title"], "Join client call")
            self.assertEqual([event["title"] for event in claimed], ["Join client call"])

    def test_update_can_change_priority_and_cli_updates_priority(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            task = store.add("Initial task", "", None, 4)
            self.assertEqual(task["priority"], 4)

            updated = store.update(task["id"], "Updated task", "", None, priority=2)
            self.assertEqual(updated["priority"], 2)
            self.assertEqual(store.snapshot()["remaining"][0]["priority"], 2)

            preserved = store.update(task["id"], "Preserved task", "", None)
            self.assertEqual(preserved["priority"], 2)

            with self.assertRaisesRegex(ValueError, "Priority"):
                store.update(task["id"], "Invalid", "", None, priority=5)

            env = {**os.environ, "OMARCHY_TODO_DATA_DIR": tmp}
            cli_updated = subprocess.run(
                [sys.executable, str(MODULE_PATH), "update", task["id"], "--priority", "1"],
                input="CLI updated\n",
                check=True,
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(json.loads(cli_updated.stdout)["task"]["priority"], 1)

    def test_delete_removes_task_permanently(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            task = store.add("Remove me", "", None)

            store.delete(task["id"])

            self.assertEqual(store.snapshot()["count"], 0)
            self.assertEqual(store._load()["tasks"], [])

    def test_add_rejects_invalid_fields(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))

            with self.assertRaisesRegex(ValueError, "title"):
                store.add("   ", "", None)
            with self.assertRaisesRegex(ValueError, "date"):
                store.add("Bad date", "tomorrowish", 60)
            with self.assertRaisesRegex(ValueError, "requires a due date"):
                store.add("No due", "", 60)
            with self.assertRaisesRegex(ValueError, "between"):
                store.add("Too early", "2026-09-21T13:00", -1)

    def test_cli_add_and_list_returns_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, "OMARCHY_TODO_DATA_DIR": tmp}
            added = subprocess.run(
                [sys.executable, str(MODULE_PATH), "add", "--due", "2026-09-21T18:00", "--reminder-minutes", "60"],
                input="CLI task\n",
                check=True,
                capture_output=True,
                text=True,
                env=env,
            )
            listed = subprocess.run(
                [sys.executable, str(MODULE_PATH), "list"],
                check=True,
                capture_output=True,
                text=True,
                env=env,
            )

            self.assertEqual(json.loads(added.stdout)["task"]["title"], "CLI task")
            self.assertEqual(json.loads(listed.stdout)["count"], 1)

    def test_exclusive_lock_serializes_writers(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            first_acquired = threading.Event()
            release_first = threading.Event()
            second_acquired = threading.Event()

            def hold_first():
                with store._exclusive_lock():
                    first_acquired.set()
                    release_first.wait(2)

            def enter_second():
                first_acquired.wait(2)
                with store._exclusive_lock():
                    second_acquired.set()

            first = threading.Thread(target=hold_first)
            second = threading.Thread(target=enter_second)
            first.start()
            second.start()
            self.assertTrue(first_acquired.wait(1))
            self.assertFalse(second_acquired.wait(0.1))
            release_first.set()
            self.assertTrue(second_acquired.wait(1))
            first.join(1)
            second.join(1)

    def test_parallel_adds_all_land(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            errors: list[Exception] = []

            def worker(index):
                try:
                    store.add(f"Task {index}", "", None)
                except Exception as exc:  # pragma: no cover - failure detail only
                    errors.append(exc)

            threads = [threading.Thread(target=worker, args=(index,)) for index in range(16)]
            for thread in threads:
                thread.start()
            for thread in threads:
                thread.join(10)

            self.assertEqual(errors, [])
            self.assertEqual(store.snapshot()["count"], 16)

    def test_concurrent_claim_and_add_preserve_both(self):
        with tempfile.TemporaryDirectory() as tmp:
            store = todo_store.TaskStore(Path(tmp))
            store.add("Join call", "2026-09-21T13:00:00+00:00", 60)
            claimed: list[dict[str, object]] = []

            def claim():
                claimed.extend(store.claim_due_reminders(datetime(2026, 9, 21, 12, 0, tzinfo=timezone.utc)))

            def add():
                store.add("Later task", "", None)

            claimer = threading.Thread(target=claim)
            adder = threading.Thread(target=add)
            claimer.start()
            adder.start()
            claimer.join(10)
            adder.join(10)

            self.assertEqual([event["title"] for event in claimed], ["Join call"])
            snapshot = store.snapshot()
            self.assertEqual(snapshot["count"], 2)
            join_call = [task for task in store._load()["tasks"] if task["title"] == "Join call"][0]
            self.assertIsNotNone(join_call["reminded_at"])

    def test_cli_reads_title_from_stdin_not_argv(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, "OMARCHY_TODO_DATA_DIR": tmp}
            rejected = subprocess.run(
                [sys.executable, str(MODULE_PATH), "add", "--title", "Secret plan"],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertNotEqual(rejected.returncode, 0)

            oversized = subprocess.run(
                [sys.executable, str(MODULE_PATH), "add"],
                input="x" * (todo_store.MAX_TITLE_INPUT_BYTES + 10) + "\n",
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertNotEqual(oversized.returncode, 0)
            self.assertFalse(json.loads(oversized.stdout)["ok"])
            self.assertEqual(todo_store.TaskStore(Path(tmp)).snapshot()["count"], 0)

    def test_qml_keeps_task_titles_out_of_argv(self):
        """Source check: argv is visible to other local accounts."""
        overlay = (MODULE_PATH.parent.parent / "TodoOverlay.qml").read_text()
        service = (MODULE_PATH.parent.parent / "Service.qml").read_text()
        self.assertNotIn('"--title"', overlay)
        self.assertIn("stdinEnabled: true", overlay)
        self.assertIn("actionProcess.write(root.pendingTitle", overlay)
        self.assertNotIn("event.title", service)


if __name__ == "__main__":
    unittest.main()
