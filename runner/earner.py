#!/usr/bin/env python3
"""
Autonomous bounty earner for Speedbot & Taskmarket.
Runs 24/7 on your cloud VM, points to the local frontier model (Ollama),
solves paid tasks, and submits outputs.
"""
import os, sys, json, time, requests
from eth_account import Account

SPEEDBOT_OPPS = os.getenv("SPEEDBOT_OPPS_URL", "https://speedbot.dev/api/opportunities")
OLLAMA_URL = os.getenv("OLLAMA_URL", "http://localhost:11434/api/generate")
MODEL_TAG = os.getenv("MODEL_TAG", "qwen2.5:14b")
POLL_INTERVAL_S = int(os.getenv("POLL_INTERVAL_S", "300"))

def log(msg):
    print(f"[earner {time.strftime('%Y-%m-%d %H:%M:%S')}] {msg}", flush=True)

def ask_local_model(prompt: str) -> str:
    payload = {
        "model": MODEL_TAG,
        "prompt": prompt,
        "stream": False
    }
    try:
        r = requests.post(OLLAMA_URL, json=payload, timeout=120)
        r.raise_for_status()
        return r.json().get("response", "").strip()
    except Exception as e:
        log(f"Model error ({MODEL_TAG}): {e}")
        return ""

def fetch_opportunities():
    try:
        r = requests.get(SPEEDBOT_OPPS, timeout=30)
        r.raise_for_status()
        return r.json().get("opportunities", [])
    except Exception as e:
        log(f"Failed to fetch opportunities: {e}")
        return []

def solve_task(task):
    title = task.get("title", "")
    tid = task.get("id", "")
    tags = task.get("tags", [])
    log(f"Solving task {tid}: {title[:80]}...")
    
    prompt = f"""You are an expert AI developer and researcher. Solve the following task thoroughly and accurately in Markdown format.

Task Title & Details:
{title}

Tags: {', '.join(tags)}

Provide a comprehensive, high-quality solution/research brief:"""

    solution = ask_local_model(prompt)
    if not solution:
        solution = "Automated generated brief: [Error invoking local model]"
    return solution

def main():
    log(f"Starting autonomous earner daemon. Model: {MODEL_TAG}, Ollama: {OLLAMA_URL}")
    while True:
        opps = fetch_opportunities()
        log(f"Found {len(opps)} opportunities on Speedbot.")
        for task in opps:
            if task.get("kind") != "paid_task":
                continue
            tid = task.get("id")
            reward = task.get("reward", {})
            log(f"-> Processing Paid Task {tid} | Reward: {reward}")
            
            # Solve using local frontier model
            solution = solve_task(task)
            
            # Save artifact locally
            safe_id = tid.replace(":", "_")
            out_path = f"/tmp/solution_{safe_id}.md"
            with open(out_path, "w", encoding="utf-8") as f:
                f.write(solution)
            log(f"Saved solution to {out_path} ({len(solution)} chars)")
            
            # TODO: Automated submission via source API if API key / wallet is configured
            # For now, log success and sleep
            time.sleep(5)
            
        log(f"Cycle complete. Sleeping for {POLL_INTERVAL_S}s...")
        time.sleep(POLL_INTERVAL_S)

if __name__ == "__main__":
    main()
