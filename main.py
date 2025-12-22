import os
import redis
from fastapi import FastAPI

app = FastAPI()

# 關鍵：優先讀取環境變數 REDIS_HOST，讀不到才用 localhost
# 這樣在本機開發 (localhost) 和雲端部署 (redis_db) 都能通
redis_host = os.getenv("REDIS_HOST", "localhost")
print(f"🚀 Connecting to Redis at: {redis_host}")

try:
    r = redis.Redis(host=redis_host, port=6379, decode_responses=True)
except Exception as e:
    print(f"❌ Failed to connect to Redis: {e}")

@app.get("/")
def read_root():
    try:
        # 每次重新整理網頁，計數器 +1
        count = r.incr("hits")
        return {
            # 原本是 "Hello, Wayne! This is ECS Fargate!"
            # 改成下面這樣 (加一個 v2 標記)
            "message": "Hello, Wayne! This is CI/CD v2!",
            "visit_count": count,
            "redis_host": redis_host
        }
    except Exception as e:
        return {
            "message": "Redis connection failed",
            "error": str(e),
            "redis_host": redis_host
        }