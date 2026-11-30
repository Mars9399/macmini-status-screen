import argparse

from macstatus.server import PORT, headless, serve


def main() -> None:
    parser = argparse.ArgumentParser(description="Mac mini 状态副屏控制程序")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=PORT)
    parser.add_argument("--headless", action="store_true", help="启动时打开无 HDMI 保持运行")
    args = parser.parse_args()
    if args.headless:
        headless.enable()
    serve(args.host, args.port)


if __name__ == "__main__":
    main()
