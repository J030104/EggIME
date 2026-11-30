#!/usr/bin/env python3
"""EggIME candidate likelihood service. Original implementation; local files only."""
from __future__ import annotations

import argparse
import hmac
import json
import math
import os
from pathlib import Path
import socket
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

PREFIX = "中文句子："
MAX_BODY_BYTES = 131_072
MAX_CANDIDATES = 64
MAX_CONTEXT_CHARACTERS = 512
MAX_CANDIDATE_CHARACTERS = 256
MAX_SEQUENCE_TOKENS = 512
MAX_TOTAL_TOKENS = 8_192
LOW_SCORE = -1.0e30


class InputLimitError(ValueError):
    pass


def validate_payload(payload: object) -> tuple[list[str], str]:
    if not isinstance(payload, dict):
        raise ValueError("object_required")
    candidates = payload.get("sentences")
    context = payload.get("context", "")
    if not isinstance(candidates, list) or not all(isinstance(s, str) for s in candidates):
        raise ValueError("sentences_must_be_strings")
    if not isinstance(context, str):
        raise ValueError("context_must_be_string")
    if not 1 <= len(candidates) <= MAX_CANDIDATES:
        raise InputLimitError("candidate_limit")
    if len(context) > MAX_CONTEXT_CHARACTERS:
        raise InputLimitError("context_limit")
    if any(not sentence or len(sentence) > MAX_CANDIDATE_CHARACTERS for sentence in candidates):
        raise InputLimitError("sentence_limit")
    return candidates, context


class LikelihoodScorer:
    def __init__(self, model_directory: Path, cpu: bool = False):
        # No downloading, implicit HF credentials, remote model code, or user-site imports.
        os.environ["HF_HUB_OFFLINE"] = "1"
        os.environ["TRANSFORMERS_OFFLINE"] = "1"
        os.environ["HF_HUB_DISABLE_IMPLICIT_TOKEN"] = "1"
        import mlx.core as mx
        from mlx_lm import load

        self.mx = mx
        if cpu:
            mx.set_default_device(mx.cpu)
        elif mx.metal.is_available():
            mx.set_default_device(mx.gpu)
        else:
            raise RuntimeError("metal_unavailable")
        mx.set_cache_limit(128 * 1024 * 1024)
        self.model, self.tokenizer = load(
            str(model_directory),
            tokenizer_config={"local_files_only": True, "trust_remote_code": False},
        )
        self.device = "cpu" if cpu else "gpu"

    def score(self, candidates: list[str], context: str) -> list[float]:
        mx = self.mx
        prefix = PREFIX + context
        prefix_tokens = self.tokenizer.encode(prefix, add_special_tokens=False)
        rows = [
            self.tokenizer.encode(prefix + sentence, add_special_tokens=False)
            for sentence in candidates
        ]
        if any(len(row) > MAX_SEQUENCE_TOKENS for row in rows):
            raise InputLimitError("sequence_token_limit")
        if sum(map(len, rows)) > MAX_TOTAL_TOKENS:
            raise InputLimitError("total_token_limit")
        # Re-tokenization can merge the end of context with the first candidate token.
        shared = len(prefix_tokens)
        for row in rows:
            matched = 0
            for a, b in zip(prefix_tokens[:shared], row):
                if a != b:
                    break
                matched += 1
            shared = min(shared, matched)
        shared = max(1, shared)
        scores: list[float] = []
        try:
            for row in rows:
                if len(row) <= shared:
                    scores.append(LOW_SCORE)
                    continue
                inputs = mx.array(row, dtype=mx.int32)[None, :]
                logits = self.model(inputs, cache=None)[0, :-1, :].astype(mx.float32)
                log_probabilities = logits - mx.logsumexp(logits, axis=-1, keepdims=True)
                targets = mx.array(row[1:], dtype=mx.int32)[:, None]
                observed = mx.take_along_axis(log_probabilities, targets, axis=1)[:, 0]
                score = float(mx.sum(observed[shared - 1 :]).item())
                scores.append(score if math.isfinite(score) else LOW_SCORE)
                del inputs, logits, log_probabilities, targets, observed
            return scores
        finally:
            mx.clear_cache()


class RerankHTTPServer(HTTPServer):
    allow_reuse_address = False

    def __init__(self, address: tuple[str, int], token: str, scorer: LikelihoodScorer):
        super().__init__(address, RerankHandler)
        self.token = token
        self.scorer = scorer


class RerankHandler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "EggIMERerank/1"
    sys_version = ""

    def setup(self):
        super().setup()
        self.connection.settimeout(2.0)

    def log_message(self, *_):
        # Do not put typed sentences or authentication headers in logs.
        pass

    def send_error(self, code, message=None, explain=None):
        self.respond(code, {"error": "http_request_rejected"})

    def respond(self, code: int, body: dict):
        payload = json.dumps(body, ensure_ascii=True, allow_nan=False).encode("utf-8")
        try:
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(payload)
        except (BrokenPipeError, ConnectionResetError, socket.timeout):
            pass
        self.close_connection = True

    def authorized(self) -> bool:
        supplied = self.headers.get("Authorization", "")
        return hmac.compare_digest(
            supplied.encode("utf-8"), ("Bearer " + self.server.token).encode("utf-8")
        )

    def do_GET(self):
        if not self.authorized():
            return self.respond(401, {"error": "unauthorized"})
        if self.path != "/health":
            return self.respond(404, {"error": "not_found"})
        self.respond(200, {"ok": True, "protocol": 1})

    def do_POST(self):
        if not self.authorized():
            return self.respond(401, {"error": "unauthorized"})
        if self.path != "/score":
            return self.respond(404, {"error": "not_found"})
        if self.headers.get("Transfer-Encoding"):
            return self.respond(400, {"error": "content_length_required"})
        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return self.respond(400, {"error": "invalid_content_length"})
        if not 1 <= length <= MAX_BODY_BYTES:
            return self.respond(413, {"error": "body_limit"})
        try:
            data = self.rfile.read(length)
            if len(data) != length:
                return self.respond(400, {"error": "incomplete_body"})
            payload = json.loads(data.decode("utf-8"))
            candidates, context = validate_payload(payload)
            scores = self.server.scorer.score(candidates, context)
        except InputLimitError as error:
            return self.respond(422, {"error": str(error)})
        except (ValueError, UnicodeError):
            return self.respond(400, {"error": "invalid_request"})
        except (socket.timeout, ConnectionResetError):
            self.close_connection = True
            return
        except Exception:
            return self.respond(503, {"error": "inference_failed"})
        self.respond(200, {"scores": scores})


def watch_parent(parent_pid: int):
    while True:
        if os.getppid() != parent_pid:
            os._exit(0)
        try:
            os.kill(parent_pid, 0)
        except ProcessLookupError:
            os._exit(0)
        except PermissionError:
            pass
        threading.Event().wait(1.0)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--port", type=int, default=0)
    parser.add_argument("--watch-parent", action="store_true")
    parser.add_argument("--parent-pid", type=int, default=os.getppid())
    parser.add_argument("--cpu", action="store_true")
    args = parser.parse_args()
    token = os.environ.pop("EGGIME_RERANK_TOKEN", "")
    if len(token) < 32:
        raise SystemExit("A per-process authentication token is required.")
    if not args.model.is_dir():
        raise SystemExit("The local model directory is unavailable.")
    if args.watch_parent:
        threading.Thread(target=watch_parent, args=(args.parent_pid,), daemon=True).start()
    scorer = LikelihoodScorer(args.model.resolve(), cpu=args.cpu)
    scorer.score(["今天心情很好", "今天新情很好"], "")
    server = RerankHTTPServer(("127.0.0.1", args.port), token, scorer)
    print(
        json.dumps({
            "event": "ready", "protocol": 1, "port": server.server_port,
            "device": scorer.device, "max_candidates": MAX_CANDIDATES,
            "max_sequence_tokens": MAX_SEQUENCE_TOKENS,
        }),
        flush=True,
    )
    try:
        server.serve_forever(poll_interval=0.25)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
