from fastapi.testclient import TestClient
from main import app

# 建立一個虛擬的測試客戶端
client = TestClient(app)

def test_read_root():
    """
    這是一個基本的煙霧測試 (Smoke Test)。
    我們嘗試對首頁發出 GET 請求，
    不管 Redis 有沒有連上，程式都不應該崩潰 (Crash)，
    而且必須回傳 HTTP 200 OK。
    """
    response = client.get("/")

    # 斷言 (Assert)：檢查結果是否符合預期
    assert response.status_code == 200
    assert "message" in response.json()