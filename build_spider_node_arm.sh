#!/bin/sh
set -eu

WORK_DIR="/mnt/dev/spider_work"
OUT_DIR="$WORK_DIR/zig-out/bin"
CACHE_DIR="/mnt/data/zig_cache"

mkdir -p "$OUT_DIR" "$CACHE_DIR" /tmp/zig-cache

if [ ! -f "$WORK_DIR/sqlite3.o" ]; then
  gcc -O2 -fPIC -DSQLITE_THREADSAFE=1 \
    -c "$WORK_DIR/sqlite3.c" -o "$WORK_DIR/sqlite3.o"
fi

/mnt/dev/zig017/zig build-obj "$WORK_DIR/src/main.zig" \
  -I"$WORK_DIR" -I/mnt/dev/third_party/zmq/include \
  -lc \
  --cache-dir "$CACHE_DIR" \
  --global-cache-dir "$CACHE_DIR" \
  -femit-bin="$OUT_DIR/main.o"

rm -f "$OUT_DIR/spider_node"
g++ "$OUT_DIR/main.o" "$WORK_DIR/sqlite3.o" \
  /mnt/dev/third_party/zmq/lib/libzmq.a \
  -lpthread -ldl -lm \
  -o "$OUT_DIR/spider_node"

ls -lh "$WORK_DIR/sqlite3.o" "$OUT_DIR/main.o" "$OUT_DIR/spider_node"
