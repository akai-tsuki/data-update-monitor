# ビルドはリポジトリルートをコンテキストとして実行する:
#   docker build -f demo_data_generator/Dockerfile -t demo-data-generator .
FROM python:3.12-slim

WORKDIR /app

COPY demo_data_generator/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY demo_data_generator/ ./demo_data_generator/

ENTRYPOINT ["python", "-m", "demo_data_generator.main"]
