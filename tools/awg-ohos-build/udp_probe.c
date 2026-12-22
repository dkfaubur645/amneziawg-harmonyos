/* UDP egress probe for HarmonyOS: send a packet to a public resolver,
 * report connect/sendto/recv results. Built with the OHOS NDK clang. */
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <netinet/udp.h>
#include <arpa/inet.h>

static int try_target(const char *host, int port, int use_connect) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) { printf("socket: %s\n", strerror(errno)); return -1; }
    struct sockaddr_in sa;
    memset(&sa, 0, sizeof(sa));
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    inet_pton(AF_INET, host, &sa.sin_addr);

    /* one DNS query payload (qname for cloudflare.com, type A) */
    unsigned char pkt[] = {
        0x12,0x34, 0x01,0x00, 0x00,0x01, 0x00,0x00, 0x00,0x00, 0x00,0x00,
        0x0b,'c','l','o','u','d','f','l','a','r','e',0x03,'c','o','m',0x00,
        0x00,0x01, 0x00,0x01
    };
    int rc;
    if (use_connect) {
        rc = connect(fd, (struct sockaddr *)&sa, sizeof(sa));
        printf("  connect(%s:%d): %d (%s)\n", host, port, rc, rc < 0 ? strerror(errno) : "ok");
        rc = send(fd, pkt, sizeof(pkt), 0);
    } else {
        rc = sendto(fd, pkt, sizeof(pkt), 0, (struct sockaddr *)&sa, sizeof(sa));
        printf("  sendto(%s:%d): %d (%s)\n", host, port, rc, rc < 0 ? strerror(errno) : "ok");
    }
    if (rc < 0) { close(fd); return -1; }

    struct timeval tv = { .tv_sec = 3, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    unsigned char buf[1500];
    ssize_t n = recv(fd, buf, sizeof(buf), 0);
    printf("  recv: %zd (%s)\n", n, n < 0 ? strerror(errno) : "ok");
    close(fd);
    return (int)n;
}

int main(int argc, char **argv) {
    const char *host = argc > 1 ? argv[1] : "1.1.1.1";
    printf("== unconnected sendto ==\n");
    try_target(host, 53, 0);
    printf("== connected send ==\n");
    try_target(host, 53, 1);
    printf("== endpoint-style:  (send only, 1s rcv) ==\n");
    {
        int fd = socket(AF_INET, SOCK_DGRAM, 0);
        struct sockaddr_in sa = {0};
        sa.sin_family = AF_INET; sa.sin_port = htons(4430);
        inet_pton(AF_INET, "5.45.106.120", &sa.sin_addr);
        unsigned char pkt[148] = {0};
        pkt[0] = 0x01; /* handshake initiation type */
        int rc = sendto(fd, pkt, sizeof(pkt), 0, (struct sockaddr *)&sa, sizeof(sa));
        printf("  sendto( %zu bytes): %d (%s)\n", sizeof(pkt), rc, rc < 0 ? strerror(errno) : "ok");
        struct timeval tv = { .tv_sec = 1, .tv_usec = 0 };
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        unsigned char buf[1500];
        ssize_t n = recv(fd, buf, sizeof(buf), 0);
        printf("  recv: %zd (%s)\n", n, n < 0 ? strerror(errno) : "ok");
        close(fd);
    }
    return 0;
}