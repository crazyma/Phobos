"""Pure tests for the on-disk FileCache."""

from __future__ import annotations

import os
import time

from etl.cache import FileCache


def test_roundtrip(tmp_path):
    cache = FileCache(tmp_path)
    assert cache.get("k") is None

    cache.set("k", {"a": 1, "b": [1, 2, 3]})
    assert cache.get("k") == {"a": 1, "b": [1, 2, 3]}


def test_distinct_keys_do_not_collide(tmp_path):
    cache = FileCache(tmp_path)
    cache.set("teams?sportId=1", {"level": "mlb"})
    cache.set("teams?sportId=11", {"level": "aaa"})

    assert cache.get("teams?sportId=1") == {"level": "mlb"}
    assert cache.get("teams?sportId=11") == {"level": "aaa"}


def test_expired_entry_returns_none(tmp_path):
    cache = FileCache(tmp_path, ttl_seconds=0.0)
    cache.set("k", {"v": 1})
    # ttl 0 → any positive age is stale; nudge mtime into the past
    path = next(tmp_path.glob("*.json"))
    os.utime(path, (time.time() - 10, time.time() - 10))
    assert cache.get("k") is None


def test_corrupt_file_returns_none(tmp_path):
    cache = FileCache(tmp_path)
    cache.set("k", {"v": 1})
    path = next(tmp_path.glob("*.json"))
    path.write_text("{not json", encoding="utf-8")
    assert cache.get("k") is None


def _age(path, seconds):
    past = time.time() - seconds
    os.utime(path, (past, past))


def test_prune_removes_expired_and_keeps_fresh(tmp_path):
    cache = FileCache(tmp_path, ttl_seconds=60)
    cache.set("old", {"v": 1})
    cache.set("new", {"v": 2})
    old_path = cache._path("old")
    _age(old_path, 120)

    assert cache.prune() == 1
    assert not old_path.exists()
    assert cache.get("new") == {"v": 2}


def test_prune_removes_stale_tmp_leftovers(tmp_path):
    # A crash between write and rename leaves *.json.tmp behind; it is never read.
    cache = FileCache(tmp_path, ttl_seconds=60)
    leftover = tmp_path / "deadbeef.json.tmp"
    leftover.write_text("{", encoding="utf-8")
    _age(leftover, 120)

    assert cache.prune() == 1
    assert not leftover.exists()


def test_prune_with_negative_ttl_keeps_everything(tmp_path):
    cache = FileCache(tmp_path, ttl_seconds=-1)
    cache.set("k", {"v": 1})
    _age(cache._path("k"), 10 * 365 * 24 * 3600)

    assert cache.prune() == 0
    assert cache.get("k") == {"v": 1}


def test_prune_missing_root_is_a_no_op(tmp_path):
    cache = FileCache(tmp_path / "never-created")
    assert cache.prune() == 0
