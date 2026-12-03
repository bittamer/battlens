// Linux-only C APIs that Glibc's Swift module does not expose.
// Only the battlens target imports this, and only on Linux.
#ifndef CBATTLENS_LINUX_SHIM_H
#define CBATTLENS_LINUX_SHIM_H

#include <systemd/sd-bus.h>
#include <sys/socket.h>
#include <sys/timerfd.h>
#include <linux/netlink.h>

#endif
