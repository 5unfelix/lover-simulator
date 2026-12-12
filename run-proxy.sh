#!/bin/sh
# 只监听本机回环，GZCTF 只暴露 5000，8081 不对外
exec gunicorn \
  --worker-class gthread \
  --workers 1 \
  --threads 4 \
  --timeout 120 \
  --bind 127.0.0.1:8081 \
  llm_proxy:app
