# ビルドはリポジトリルートをコンテキストとして実行する:
#   docker build -f check_job/Dockerfile -t check-job .
FROM python:3.12-slim

WORKDIR /app

COPY check_job/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY check_job/ ./check_job/

ENTRYPOINT ["python", "-m", "check_job.main"]
