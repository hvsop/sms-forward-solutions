#!/usr/bin/env python3
"""Create an offline, private receiver connection code. Never contacts a server."""
import argparse
import base64
import html
import io
import ipaddress
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

PREFIX = "private-sms:connect:v1:"


def normalize_endpoint(value):
    if not isinstance(value, str) or not value or len(value) > 512:
        raise ValueError("需要不超过 512 字符的 HTTPS 服务地址。")
    if any(c.isspace() or ord(c) < 33 or ord(c) > 126 for c in value) or any(c in value for c in "\\%?#"):
        raise ValueError("服务地址不能含空白、转义字符、查询或片段。")
    parts = urlsplit(value)
    if parts.scheme != "https" or not parts.hostname or parts.username is not None or parts.password is not None or parts.path not in ("", "/"):
        raise ValueError("使用 HTTPS origin，不包含用户信息或路径。")
    host = parts.hostname
    if ":" in host:
        ipaddress.IPv6Address(host)
        authority = "[" + host.lower() + "]"
    else:
        if len(host) > 253 or not all(re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?", p) for p in host.split(".")):
            raise ValueError("服务地址的主机名无效。")
        authority = host.lower()
    if parts.netloc.endswith(":"):
        raise ValueError("端口不能为空。")
    port = parts.port
    if port is not None:
        if not 1 <= port <= 65535:
            raise ValueError("端口超出范围。")
        authority += ":" + str(port)
    return "https://" + authority


def connection_code(account, endpoint=None):
    if not isinstance(account, dict):
        raise ValueError("邀请文件必须为 JSON 对象。")
    token = account.get("read_token")
    if not isinstance(token, str) or re.fullmatch(r"[a-fA-F0-9]{64}", token) is None:
        raise ValueError("邀请文件缺少有效的 64 位读取令牌。")
    origin = normalize_endpoint(endpoint if endpoint is not None else account.get("endpoint"))
    data = json.dumps({"endpoint": origin, "read_token": token.lower()}, separators=(",", ":"), ensure_ascii=False).encode()
    if len(data) > 1024:
        raise ValueError("连接信息过长。")
    return origin, PREFIX + base64.urlsafe_b64encode(data).decode().rstrip("=")


def qr_page(origin, code):
    try:
        import qrcode
        from qrcode.image.svg import SvgPathImage
    except ImportError:
        raise ValueError("生成二维码需先安装 qrcode：python3 -m pip install 'qrcode>=8,<9'；或去掉 --qr 仅生成连接码。") from None
    qr = qrcode.QRCode(error_correction=qrcode.constants.ERROR_CORRECT_M, box_size=8, border=4)
    qr.add_data(code)
    qr.make(fit=True)
    output = io.BytesIO()
    qr.make_image(image_factory=SvgPathImage).save(output)
    svg = output.getvalue().decode()
    if svg.startswith("<?xml"):
        svg = svg.split("?>", 1)[1]
    return ("<!doctype html><html lang=\"zh-CN\"><meta charset=\"utf-8\">"
            "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">"
            "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\">"
            "<title>private-sms 私人连接二维码</title><style>body{font:17px system-ui;margin:32px auto;padding:0 24px;max-width:560px;color:#182334}"
            "svg{width:100%;height:auto;background:white}p{line-height:1.6}strong{color:#9b3518}</style>"
            "<h1>连接你的收件箱</h1><p>在新版接收端点“扫码连接”，扫描下方二维码，核对服务地址后连接。</p>"
            "<p>服务地址：" + html.escape(origin) + "</p>" + svg +
            "<p><strong>这是长期账户凭据，任何持有者都能访问你的收件箱。</strong>仅交给该账户本人，勿上传公开网页、Issue 或公共二维码工具。</p>"
            "<p>妥善私下保存，换机时可以再次使用。它不是发送端配对码，不会撤销旧接收设备的访问权。</p>"
            "<p>此页面完全离线，无外部资源或网络请求。</p></html>").encode()


def write_kit(destination, origin, code, page=None):
    destination = Path(destination)
    # An existing directory (including symlinks) is never reused or overwritten.
    destination.mkdir(mode=0o700, parents=False, exist_ok=False)
    files = {"connection.txt": (code + "\n").encode()}
    if page is not None:
        files["connection.html"] = page
    for name, content in files.items():
        fd = os.open(destination / name, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(fd, "wb") as output:
            output.write(content)


def main(argv=None):
    parser = argparse.ArgumentParser(description="从已有邀请文件生成私人连接码/离线二维码，不创建或修改账户。")
    parser.add_argument("--invitation", required=True, type=Path, help="包含 read_token 和 endpoint 的私有 JSON 文件")
    parser.add_argument("--endpoint", help="可选：覆盖服务地址（例如已确认同一服务的短域名）")
    parser.add_argument("--out", required=True, type=Path, help="不存在的新目录；建议放在已忽略的 invitations/ 下，父目录需已存在")
    parser.add_argument("--qr", action="store_true", help="另外生成离线 HTML 二维码；需要 Python qrcode 包")
    args = parser.parse_args(argv)
    try:
        if args.invitation.stat().st_size > 16384:
            raise ValueError("邀请文件过大。")
        account = json.loads(args.invitation.read_text(encoding="utf-8"))
        origin, code = connection_code(account, args.endpoint)
        page = qr_page(origin, code) if args.qr else None
        write_kit(args.out, origin, code, page)
    except (OSError, ValueError, TypeError):
        # Do not include parsed input, tokens, URLs or filesystem contents in logs.
        print("生成失败：检查邀请文件、HTTPS 地址、输出目录是否已存在，以及 --qr 所需的 qrcode 依赖。未修改服务器或账户。", file=sys.stderr)
        return 1
    print("私人连接信息已生成：" + str(args.out / "connection.txt"))
    if args.qr:
        print("离线二维码：" + str(args.out / "connection.html"))
    print("这些文件等同账户密码；仅私下保存和交给对应用户，不要放入公开下载目录。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
