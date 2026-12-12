# 08 — lmi 上的 Docker 与原生构建限制

> **记录归属**：本文只记录**设备层**问题（内核/启动链/构建环境）。
> sandbox-runner 自身的工程适配（compose、docker-shim、nsjail 策略、E2E）
> 在 kernelift 仓库：`docs/deploy-lmi-sandbox-runner.md` / `deploy/lmi/runner/`。

lmi 能跑 `dockerd`，也能跑普通容器，但它不是标准服务器内核。
把「在 x86 服务器上成立」的容器工具链原样搬过来，会在几个地方静默失效。

## 实测限制一览

| # | 现象 | 根因（设备层） | 影响面 |
|---|---|---|---|
| 1 | `docker exec <cid> ls /` 看到 `/newroot`、`init_functions.sh` | PID 1 是 initramfs 的 busybox ash，用 `chroot` 而非 `pivot_root` 切根；crun setns 后没 chroot 到容器根 | 所有依赖 `docker exec` 的工具：runner、健康检查、调试 |
| 2 | `docker run --cpus 1` 报 `NanoCPUs can not be set` | 内核没有 CFS 带宽控制（`cpu.cfs_quota_us` 不存在） | 所有容器级 CPU 配额参数 |
| 3 | `DOCKER_BUILDKIT=1` 构建时 `apk add` 崩：`signal arrived during cgo execution` | BuildKit 与该内核/架构组合不稳 | 镜像构建 |
| 4 | 构建阶段 `git clone https://github.com/...` 超时 | 设备出网能走 HTTP/HTTPS，但对 GitHub 不稳定/不可达 | 任何在 Dockerfile 里拉源码的构建 |
| 5 | 国内镜像并非都可用（清华 PyPI 超时、npmmirror 403） | 该网络路径的的实际可达性与开发机不同 | 构建期依赖安装 |

## H1. `docker exec` 进的不是容器根

**现象**

```sh
docker run -d --name pe alpine:3 sleep 120
docker exec pe sh -c 'ls /'
# init_functions.sh  newroot  ...   ← initramfs 的根，不是 alpine 的根
```

**根因**

启动链是 `boot.img → initramfs/init → 挂载 rootfs → chroot`（见 `02-boot-chain.md`）。
PID 1 的 `/` 永远是 initramfs。container runtime 在执行 `exec` 时只做了 setns，
没有再做一次 `chroot` 到容器 rootfs，于是执行落回 initramfs 根。

**可用的进入方式**

```sh
PID=$(docker inspect -f '{{.State.Pid}}' <cid>)
nsenter -t "$PID" -m -u -i -n -p -r -- /bin/sh
```

`nsenter -r` 会切到目标进程的 root，能正确看到容器文件系统。
镜像自带的 `HEALTHCHECK` 走 daemon 侧 exec，CLI 层绕不开，
工程上只能禁用内置健康检查、改外部 HTTP 探测。

**确认**：`docker exec pe hostname` 与 `nsenter ... hostname` 对比；
前者看到 initramfs 环境，后者看到容器 hostname。

## H2. 没有 CFS 带宽控制

**现象**

```sh
docker run --rm --cpus 1 alpine:3 echo ok
# NanoCPUs can not be set
```

`/sys/fs/cgroup/cpu/cpu.cfs_quota_us` 不存在。这不是 Docker 版本问题，
是内核配置/内核实现缺失。

**可用的替代**

- 用 `cpuset` 把进程钉到指定核（不限制上限，但限制可用核）
- 容器层面用 `--memory` / `--pids-limit`
- 业务层面用单并发，避免多个容器抢核

## H3. BuildKit 在 apk 阶段崩溃

**现象**：`DOCKER_BUILDKIT=1` 构建 Alpine 镜像，`apk add` 阶段报
`signal arrived during cgo execution`；同样的 `docker run alpine apk add` 直接执行正常。

**处理**：本机所有构建统一 `DOCKER_BUILDKIT=0`（legacy builder）。
这不是 Dockerfile 写错，而是构建器与内核组合的问题，改 Dockerfile 无用。

## H4. GitHub 不可达与离线源码

**现象**：Dockerfile 中 `git clone https://github.com/google/nsjail.git` 在设备上超时；
开发机（WSL2）可以访问。

**经验**：把「网络依赖」转成「随构建上下文提供的离线输入」：

1. 在可联网的开发机下载固定 commit 的源码 tarball；
2. 若源码有 submodule，把子模块内容直接内联进对应目录
   （例如 kafel 放进 `kafel/`，Makefile 检测到 `kafel/Makefile` 就不会再跑 `git submodule update`）；
3. 设备侧 Dockerfile 用 `COPY` + `tar -xzf` 代替 `git clone`。

**同理**：pip/npm 镜像要按设备侧实测可达性选择，不要照抄开发机配置。
本项目可用的组合是 USTC PyPI + npmjs 官方源；清华 PyPI 与 npmmirror 在设备上失败。

---

## 设备层经验

1. **容器工具继承宿主缺陷**：`docker exec` 是宿主 exec 能力的封装，
   宿主 PID 1 用 `chroot` 切根，exec 就可能落在错误的根。
   排障时要同时看 `/proc/1/mountinfo` 和容器内 `/proc/<pid>/root`，不要只看 Docker 输出。

2. **构建失败先分类**：是工具链 bug、网络不可达、还是依赖源不可达？
   三者解法完全不同（换 builder / 转离线输入 / 换镜像源）。
   在没有证据前不要改 Dockerfile 内容。

3. **「能联网」不等于「能访问某个站点」**：开发机能 `git clone` 不代表设备能。
   把外部依赖显式列出来，逐个在目标设备上验证，再决定要不要内联。

4. **跨架构白名单要逐项校验**：设备是 aarch64，很多工具的策略文件是按 x86_64 写的；
   syscall 名字不一致会在运行时才暴露。工程侧的映射与检查见 kernelift 仓库。

---

## 交叉引用

- 启动链与 `chroot` 根因：`docs/02-boot-chain.md`
- `pkill -f` 与工具误伤：`docs/TROUBLESHOOTING.md` C2
- 长期插电与电池：`docs/TROUBLESHOOTING.md` F4
- 工程适配与验证结果：kernelift 仓库 `docs/deploy-lmi-sandbox-runner.md`
