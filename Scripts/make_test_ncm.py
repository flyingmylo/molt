#!/usr/bin/env python3
"""把任意 FLAC/MP3 + JSON 元数据 + 封面 打包成 NCM（网易云加密容器），用于测试解包器。

用法: make_test_ncm.py <audio.flac|mp3> <out.ncm> [--json meta.json] [--cover cover.jpg] [--cover-pad 100]
"""
import base64
import json
import os
import struct
import sys

from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

CORE_KEY = bytes.fromhex("687A4852416D736F356B496E62617857")
MODIFY_KEY = bytes.fromhex("2331346C6A6B5F215C5D2630553C2728")


def pkcs7(b: bytes) -> bytes:
    pad = 16 - len(b) % 16
    return b + bytes([pad]) * pad


def aes_ecb_encrypt(key: bytes, data: bytes) -> bytes:
    enc = Cipher(algorithms.AES(key), modes.ECB()).encryptor()
    return enc.update(pkcs7(data)) + enc.finalize()


def build_key_box(key: bytes):
    box = list(range(256))
    last = 0
    ko = 0
    for i in range(256):
        swap = box[i]
        c = (swap + last + key[ko]) & 0xFF
        ko = (ko + 1) % len(key)
        box[i] = box[c]
        box[c] = swap
        last = c
    out = bytearray(256)
    for j in range(256):
        a = box[j]
        b = box[(a + j) & 0xFF]
        out[j] = box[(a + b) & 0xFF]
    return bytes(out)  # ks[j] 用于第 (j-1) 字节，即第 i 字节用 ks[(i+1) & 0xFF]


def main():
    args = sys.argv[1:]
    audio_path, out_path = args[0], args[1]
    meta = None
    cover = b""
    cover_pad = 0
    i = 2
    while i < len(args):
        if args[i] == "--json":
            meta = json.load(open(args[i + 1], encoding="utf-8"))
            i += 2
        elif args[i] == "--cover":
            cover = open(args[i + 1], "rb").read()
            i += 2
        elif args[i] == "--cover-pad":
            cover_pad = int(args[i + 1])
            i += 2
        else:
            i += 1

    key = os.urandom(16)
    key_data = bytes(b ^ 0x64 for b in aes_ecb_encrypt(CORE_KEY, b"neteasecloudmusic" + key))

    if meta is not None:
        plain = ("music:" + json.dumps(meta, ensure_ascii=False)).encode("utf-8")
        blob = b"163 key(Don't modify):" + base64.b64encode(aes_ecb_encrypt(MODIFY_KEY, plain))
        meta_data = bytes(b ^ 0x63 for b in blob)
    else:
        meta_data = b""

    ks = build_key_box(key)
    audio = open(audio_path, "rb").read()
    pattern = bytes(ks[(i + 1) & 0xFF] for i in range(256))
    enc_audio = bytes(b ^ pattern[i % 256] for i, b in enumerate(audio))

    with open(out_path, "wb") as f:
        f.write(b"CTENFDAM")
        f.write(b"\x00\x00")
        f.write(struct.pack("<I", len(key_data)) + key_data)
        f.write(struct.pack("<I", len(meta_data)) + meta_data)
        f.write(struct.pack("<I", 0))  # crc32（参考实现忽略）
        f.write(b"\x00")
        f.write(struct.pack("<I", len(cover) + cover_pad))  # cover_frame_len
        f.write(struct.pack("<I", len(cover)))  # image_len
        f.write(cover + b"\x00" * cover_pad)
        f.write(enc_audio)
    print(f"wrote {out_path}: key {len(key)}B, meta {len(meta_data)}B, cover {len(cover)}B (+{cover_pad} pad), audio {len(audio)}B")


if __name__ == "__main__":
    main()
