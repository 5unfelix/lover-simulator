#!/bin/sh
# web 进程绝对不能带 key
unset SDJZU_API_KEY
unset SDJZU_API_KEY_FILE
exec gunicorn \
  --worker-class gthread \
  --workers 1 \
  --threads 8 \
  --timeout 120 \
  --graceful-timeout 30 \
  --bind 0.0.0.0:5000 \
  appppppp:app
