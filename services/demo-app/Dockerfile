FROM python:3.12-slim

RUN apt-get update && \
    apt-get upgrade -y && \
    apt-get clean && \
    rm -rf /var/lib/apt/lists/*

ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1

ARG APP_VERSION=local
ENV APP_VERSION=${APP_VERSION}
WORKDIR /app

RUN groupadd --system app && useradd --system --gid app app

COPY requirements.txt .

RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app

USER app

EXPOSE 8000

LABEL org.opencontainers.image.source="https://github.com/chaima-menouar/stackflow-gitops"

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
