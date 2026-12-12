"""声音心跳：用 PC 喇叭告诉你手机到底通不通，不用看屏幕。
通 -> 短促高音"嘀"；断开 -> 低音"嘟"；恢复 -> 三连上升音。
"""
import socket, sys, time, winsound

IP = "172.16.42.1"
PORT = 22
SPAN = int(sys.argv[1]) if len(sys.argv) > 1 else 360


def probe(timeout=0.6):
    s = socket.socket()
    s.settimeout(timeout)
    try:
        s.connect((IP, PORT))
        return True
    except Exception:
        return False
    finally:
        s.close()


print(f"[heartbeat] 监听 {IP}:{PORT} 共 {SPAN}s，插拔线时注意听")
last = None
t0 = time.time()
while time.time() - t0 < SPAN:
    now = probe()
    if last is None:
        print(f"[heartbeat] 初始状态: {'通' if now else '不通'}")
    if now != last:
        if last is not None:
            if now:
                for f, d in ((700, 90), (950, 90), (1250, 160)):
                    winsound.Beep(f, d)
                print(f"[heartbeat] {time.strftime('%H:%M:%S')} 上线 ↑")
            else:
                winsound.Beep(280, 400)
                print(f"[heartbeat] {time.strftime('%H:%M:%S')} 掉线 ↓")
        last = now
    elif now:
        winsound.Beep(1500, 40)
    time.sleep(1.4 if now else 0.8)
print("[heartbeat] 结束")
