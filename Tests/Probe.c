// Probe only the loopback listeners owned by Tests/run.sh. 42 means EPERM.
#include <arpa/inet.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

int main(int argc, char **argv) {
    if (argc != 4) return 90;
    int v6 = atoi(argv[1]) == 6;
    int udp = atoi(argv[2]);
    int port = atoi(argv[3]);
    int fd = socket(v6 ? AF_INET6 : AF_INET, udp ? SOCK_DGRAM : SOCK_STREAM, 0);
    if (fd < 0) return errno == EPERM ? 42 : 91;
    struct sockaddr_in a4 = { .sin_len=sizeof(a4), .sin_family=AF_INET, .sin_port=htons(port), .sin_addr.s_addr=htonl(INADDR_LOOPBACK) };
    struct sockaddr_in6 a6 = { .sin6_len=sizeof(a6), .sin6_family=AF_INET6, .sin6_port=htons(port), .sin6_addr=IN6ADDR_LOOPBACK_INIT };
    struct sockaddr *addr = v6 ? (void *)&a6 : (void *)&a4;
    unsigned int len = v6 ? sizeof(a6) : sizeof(a4);
    alarm(3);
    if (!udp && connect(fd, addr, len) != 0) return errno == EPERM ? 42 : 92;
    if (sendto(fd, "V", 1, 0, udp ? addr : NULL, udp ? len : 0) != 1) return errno == EPERM ? 42 : 93;
    char data;
    if (recv(fd, &data, 1, 0) != 1 || data != 'V') return 94;
    return 0;
}
