#include <arpa/inet.h>
#include <errno.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define RESOLVER_PORT 18053
#define MAGIC_FLAG 0x40000000

struct dyld_interpose_tuple {
    const void *replacement;
    const void *replacee;
};

#define DYLD_INTERPOSE(_replacement, _replacee) \
    __attribute__((used)) static const struct dyld_interpose_tuple \
    _interpose_##_replacee __attribute__((section("__DATA,__interpose"))) = { \
        (const void *)(unsigned long)&_replacement, \
        (const void *)(unsigned long)&_replacee \
    };

static int resolve_via_host(const char *host, struct in_addr *out) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct timeval tv = { .tv_sec = 3, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    struct sockaddr_in sin;
    memset(&sin, 0, sizeof(sin));
    sin.sin_len = sizeof(sin);
    sin.sin_family = AF_INET;
    sin.sin_port = htons(RESOLVER_PORT);
    sin.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&sin, sizeof(sin)) < 0) {
        close(fd);
        return -1;
    }
    char buf[512];
    int n = snprintf(buf, sizeof(buf), "%s\n", host);
    if (n <= 0 || n >= (int)sizeof(buf) || write(fd, buf, (size_t)n) != n) {
        close(fd);
        return -1;
    }
    ssize_t r = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (r <= 0) return -1;
    buf[r] = '\0';
    for (ssize_t i = 0; i < r; i++) {
        if (buf[i] == '\n' || buf[i] == '\r' || buf[i] == ' ') {
            buf[i] = '\0';
            break;
        }
    }
    if (buf[0] == '\0' || inet_pton(AF_INET, buf, out) != 1) return -1;
    return 0;
}

static int parse_port(const char *serv, const struct addrinfo *hints, int socktype) {
    if (!serv || serv[0] == '\0') return 0;
    char *end = NULL;
    long p = strtol(serv, &end, 10);
    if (end && *end == '\0' && p >= 0 && p <= 65535) return (int)p;
    if (strcmp(serv, "https") == 0) return 443;
    if (strcmp(serv, "http") == 0) return 80;
    struct servent *se = getservbyname(serv, socktype == SOCK_DGRAM ? "udp" : "tcp");
    return se ? ntohs((uint16_t)se->s_port) : -1;
}

static int my_getaddrinfo(const char *node, const char *service,
                          const struct addrinfo *hints, struct addrinfo **res) {
    if (!res) return EAI_NONAME;
    *res = NULL;
    if (hints && hints->ai_family == AF_INET6) {
        /* Skip IPv6 hang; tell caller no IPv6 address available unless numeric */
        if (node) {
            struct in6_addr a6;
            if (inet_pton(AF_INET6, node, &a6) == 1) {
                return getaddrinfo(node, service, hints, res);
            }
        }
        return EAI_NONAME;
    }
    if (hints && (hints->ai_flags & AI_NUMERICHOST)) {
        return getaddrinfo(node, service, hints, res);
    }
    if (!node || strcmp(node, "localhost") == 0 || strcmp(node, "127.0.0.1") == 0) {
        return getaddrinfo(node, service, hints, res);
    }
    struct in_addr ip;
    if (inet_pton(AF_INET, node, &ip) == 1) {
        return getaddrinfo(node, service, hints, res);
    }
    if (resolve_via_host(node, &ip) != 0) {
        fprintf(stderr, "gai_shim: resolve_via_host FAILED for %s\n", node);
        return EAI_AGAIN;
    }
    int socktype = (hints && hints->ai_socktype) ? hints->ai_socktype : SOCK_STREAM;
    int proto = (hints && hints->ai_protocol) ? hints->ai_protocol :
                (socktype == SOCK_DGRAM ? IPPROTO_UDP : IPPROTO_TCP);
    int port = parse_port(service, hints, socktype);
    if (port < 0) return EAI_SERVICE;

    struct addrinfo *ai = (struct addrinfo *)calloc(1, sizeof(struct addrinfo));
    struct sockaddr_in *sa = (struct sockaddr_in *)calloc(1, sizeof(struct sockaddr_in));
    if (!ai || !sa) {
        free(ai);
        free(sa);
        return EAI_MEMORY;
    }
    sa->sin_len = sizeof(struct sockaddr_in);
    sa->sin_family = AF_INET;
    sa->sin_port = htons((uint16_t)port);
    sa->sin_addr = ip;

    ai->ai_flags = MAGIC_FLAG;
    ai->ai_family = AF_INET;
    ai->ai_socktype = socktype;
    ai->ai_protocol = proto;
    ai->ai_addrlen = sizeof(struct sockaddr_in);
    ai->ai_addr = (struct sockaddr *)sa;
    if (hints && (hints->ai_flags & AI_CANONNAME)) {
        ai->ai_canonname = strdup(node);
    }
    ai->ai_next = NULL;
    *res = ai;
    char ipstr[INET_ADDRSTRLEN];
    inet_ntop(AF_INET, &ip, ipstr, sizeof(ipstr));
    fprintf(stderr, "gai_shim: %s:%d -> %s\n", node, port, ipstr);
    return 0;
}

static void my_freeaddrinfo(struct addrinfo *ai) {
    while (ai) {
        if (ai->ai_flags == MAGIC_FLAG) {
            struct addrinfo *next = ai->ai_next;
            free(ai->ai_addr);
            free(ai->ai_canonname);
            free(ai);
            ai = next;
        } else {
            freeaddrinfo(ai);
            return;
        }
    }
}

DYLD_INTERPOSE(my_getaddrinfo, getaddrinfo)
DYLD_INTERPOSE(my_freeaddrinfo, freeaddrinfo)
