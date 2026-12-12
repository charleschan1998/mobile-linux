"""静默等待设备上线，上线瞬间响三连音。平时完全安静，不吵人。"""
import socket, sys, time, winsound

IP = "172.16.42.1"
SPAN = int(sys.argv[1]) if len(sys.argv) > 1 else 2400


def probe():
    s = socket.socket()
    s.settimeout(0.7)
    try:
        s.connect((IP, 22))
        return True
    except Exception:
        return False
    finally:
        s.close()


t0 = time.time()
while time.time() - t0 < SPAN:
    if probe():
        for f, d in ((700, 100), (950, 100), (1300, 200)):
            winsound.Beep(f, d)
        print(f"[beacon] {time.strftime('%H:%M:%S')} 设备上线，用时 {int(time.time()-t0)}s")
        sys.exit(0)
    time.sleep(2)

print(f"[beacon] {SPAN}s 内设备始终未上线")
sys.exit(9)
