# 使用輕量版 Python
FROM python:3.9-slim

# 設定工作目錄
WORKDIR /app

# 先複製安裝清單 (為了 Docker Cache 機制)
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# 複製所有程式碼
COPY . .

# 宣告 Port
EXPOSE 8000

# 啟動指令
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]