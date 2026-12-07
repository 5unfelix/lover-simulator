FROM python:3.12-slim
ARG SDJZU_API_KEY=""

WORKDIR /app

COPY requirements.txt ./requirements.txt
ARG PIP_INDEX_URL=https://pypi.org/simple
RUN pip install --no-cache-dir -i ${PIP_INDEX_URL} -r requirements.txt gunicorn

# gunicorn 只能导入 .py 模块，构建时把 appppppp.y 落盘为 appppppp.py
COPY appppppp.y ./appppppp.py
COPY templates ./templates
COPY static ./static

ENV PYTHONUNBUFFERED=1 \
    SDJZUCTF_FLAG="flag{Believe_1n_Thy5elf}" \
    SDJZU_API_KEY="${SDJZU_API_KEY}" \
    COOKIE_SECURE="0"

EXPOSE 5000

# 会话存在进程内存里，所以固定 1 个 worker、用线程扛并发。
# 如果要多副本，必须把 SESSIONS 换成 Redis/数据库或做 sticky session。
CMD ["gunicorn", "--worker-class", "gthread", "--workers", "1", "--threads", "8", "--timeout", "120", "--graceful-timeout", "30", "--bind", "0.0.0.0:5000", "appppppp:app"]
