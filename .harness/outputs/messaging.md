# Cadence — Product Messaging

## Headline
**Voice typing for Mac that actually stays on your Mac.**

## One-Liner
Press a key on your Mac, speak naturally, and watch clean text land in any app — 100% private on Apple Silicon.

## Why Cadence Exists
People love speaking faster than they type, yet existing cloud dictation apps frustrate Mac users with monthly subscriptions, dropped transcripts, broken clipboards, aggressive AI rewrites that answer questions like a chatbot, and sending every word to remote servers.

Cadence is a native Swift macOS input method backed by local Apple Silicon MLX (`whisper-large-v3-turbo` + `Qwen2.5-1.5B-Instruct-4bit`). Hold **Right Option** in any app, talk the way you think, and release.

## Key Benefits
1. **Under a second, completely offline:** Verified at **793 ms median end-to-end latency** on Apple M5 with warm Metal models and zero bytes leaving `127.0.0.1`.
2. **Cleans your speech without hijacking your voice:** Removes filler words, resolves spoken self-corrections (*"Tuesday, wait no, Thursday"* becomes *"Thursday"*), adapts formatting across Slack, Mail, Notes, and code editors, and guards against chatbot replies when you dictate a question.
3. **Respects your Mac:** A frosted pill overlay with zero buttons and zero focus theft, full-UTI clipboard preservation so copied images and links stay intact, and raw audio saved locally before processing so a dictation is never lost.

## X Launch Draft (Awaiting Approval)
> I built Cadence — a 100% local voice input method for Apple Silicon Macs.
>
> Hold Right Option in any app (Slack, Mail, Notes, Cursor) and just talk:
> - Strips fillers & fixes self-corrections ('Tuesday, wait no, Thursday')
> - Never answers your questions like a chatbot
> - Keeps your clipboard untouched
> - 793 ms median speed on M5 via MLX
> - Zero cloud, zero account, zero subscription
>
> Every word stays on your Mac.
