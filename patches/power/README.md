# Power service stability

The Lineage power service writes diagnostic data to a pipe. If the reader
exits early, SIGPIPE can restart the service and interrupt active hints.
This patch lets the write return EPIPE instead.

After a fresh sync, run from the Android source root before building.

```sh
p="$PWD/device/xiaomi/veux/patches/power/lineage-power-hal-sigpipe.patch"
r=hardware/lineage/interfaces
if git -C "$r" apply --reverse --check "$p" 2>/dev/null; then
    echo "Power service fix already present"
else
    git -C "$r" apply --check "$p" && git -C "$r" apply "$p"
fi
```

For a regression test on the rebuilt image, record the service PID, close
a power service dump early and confirm that the same process remains alive.
