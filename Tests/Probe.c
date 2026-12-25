// Only use loopback addresses. 42 explicitly denotes EPERM, never timeout.
#include <arpa/inet.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int failed(int code) {
    return errno == EPERM ? 42 : code;
}

int main(int argc, char **argv) {
    alarm(5);
    if (argc == 2 && !strcmp(argv[1], "env")) {
        return getenv("VAIL_TEST_PARENT_SECRET") == NULL ? 0 : 97;
    }
    if (argc == 2 && !strcmp(argv[1], "local")) {
        int pair[2];
        if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) return 95;
        char data;
        return write(pair[0], "U", 1) == 1 && read(pair[1], &data, 1) == 1 && data == 'U' ? 0 : 96;
    }
    if (argc != 4 || (strcmp(argv[1], "6") && strcmp(argv[1], "4"))) return 90;
    int v6 = atoi(argv[1]) == 6;
    int udp = !strcmp(argv[2], "udp") || !strcmp(argv[2], "udp-connected");
    if (!udp && strcmp(argv[2], "tcp")) return 90;
    int connected = strcmp(argv[2], "udp") != 0;
    int port = atoi(argv[3]);
    if (port <= 0 || port > UINT16_MAX) return 90;
    int fd = socket(v6 ? AF_INET6 : AF_INET, udp ? SOCK_DGRAM : SOCK_STREAM, 0);
    if (fd < 0) return failed(91);
    struct sockaddr_in a4 = { .sin_len=sizeof(a4), .sin_family=AF_INET, .sin_port=htons(port), .sin_addr.s_addr=htonl(INADDR_LOOPBACK) };
    struct sockaddr_in6 a6 = { .sin6_len=sizeof(a6), .sin6_family=AF_INET6, .sin6_port=htons(port), .sin6_addr=IN6ADDR_LOOPBACK_INIT };
    struct sockaddr *addr = v6 ? (void *)&a6 : (void *)&a4;
    unsigned int len = v6 ? sizeof(a6) : sizeof(a4);
    if (connected && connect(fd, addr, len) != 0) return failed(92);
    if (sendto(fd, "V", 1, 0, connected ? NULL : addr, connected ? 0 : len) != 1) return failed(93);
    char data;
    if (recv(fd, &data, 1, 0) != 1 || data != 'V') return 94;
    return 0;
}
