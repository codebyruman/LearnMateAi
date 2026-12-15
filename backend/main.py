
from fastapi import FastAPI

app = FastAPI(
    title="LearnMate AI",
    description="AI-powered learning assistant",
    version="1.0.0"
)

@app.get("/")
def home():
    return {
        "message": "Welcome to LearnMate AI!",
        "status": "Backend is running"
    }

@app.get("/health")
def health():
    return {
        "status": "healthy"
    }
