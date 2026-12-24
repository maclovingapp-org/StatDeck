//  NetworkNative.c — 64-bit interface counters and an unprivileged ICMP echo.

#include "StatDeckNative.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <unistd.h>
#include <poll.h>
#include <time.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <netinet/ip.h>
#include <netinet/ip_icmp.h>
#include <netinet/icmp6.h>
#include <arpa/inet.h>

int sd_net_read_counters(SDNetCounters *out, int capacity) {
    if (!out || capacity <= 0) return -1;
    int mib[6] = { CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0 };
    // Asking for the size costs the kernel as much as reading the list, so the size that worked
    // last time is tried first and asked for again only when the list has outgrown it.
    static _Atomic size_t lastSize = 0;
    size_t length = 0;
    char *buffer = NULL;
    for (int attempt = 0; attempt < 3; attempt++) {
        size_t capacityBytes = attempt == 0 ? lastSize : 0;
        if (capacityBytes == 0) {
            if (sysctl(mib, 6, NULL, &capacityBytes, NULL, 0) != 0 || capacityBytes == 0) return -1;
            capacityBytes += 4096; // interfaces can appear between the two calls
        }
        buffer = malloc(capacityBytes);
        if (!buffer) return -1;
        length = capacityBytes;
        if (sysctl(mib, 6, buffer, &length, NULL, 0) == 0) { lastSize = capacityBytes; break; }
        int failure = errno;
        free(buffer);
        buffer = NULL;
        if (failure != ENOMEM) return -1;
    }
    if (!buffer) return -1;

    int written = 0;
    char *end = buffer + length;
    for (char *next = buffer; next < end && written < capacity; ) {
        struct if_msghdr *header = (struct if_msghdr *)next;
        if (header->ifm_msglen == 0) break;
        next += header->ifm_msglen;
        if (header->ifm_type != RTM_IFINFO2) continue;
        struct if_msghdr2 *h2 = (struct if_msghdr2 *)header;
        SDNetCounters *c = &out[written];
        memset(c, 0, sizeof *c);
        char name[IF_NAMESIZE] = {0};
        if (if_indextoname(h2->ifm_index, name) == NULL) continue;
        strlcpy(c->name, name, sizeof c->name);
        c->index = h2->ifm_index;
        c->flags = (uint32_t)h2->ifm_flags;
        c->type = h2->ifm_data.ifi_type;
        c->baudrate = h2->ifm_data.ifi_baudrate;
        c->inBytes = h2->ifm_data.ifi_ibytes;
        c->outBytes = h2->ifm_data.ifi_obytes;
        c->inPackets = h2->ifm_data.ifi_ipackets;
        c->outPackets = h2->ifm_data.ifi_opackets;
        c->inErrors = h2->ifm_data.ifi_ierrors;
        c->outErrors = h2->ifm_data.ifi_oerrors;
        written++;
    }
    free(buffer);
    return written;
}

static uint16_t icmp_checksum(const void *data, size_t length) {
    const uint16_t *words = data;
    uint32_t sum = 0;
    while (length > 1) { sum += *words++; length -= 2; }
    if (length == 1) sum += *(const uint8_t *)words;
    sum = (sum >> 16) + (sum & 0xffff);
    sum += (sum >> 16);
    return (uint16_t)~sum;
}

int sd_icmp_echo(const char *address, int timeoutMs, uint16_t identifier, uint16_t sequence, double *outRTT) {
    if (!address || !outRTT) return -1;
    *outRTT = 0;
    struct sockaddr_storage storage;
    memset(&storage, 0, sizeof storage);
    socklen_t addrLength = 0;
    int family = AF_INET;
    struct sockaddr_in *v4 = (struct sockaddr_in *)&storage;
    struct sockaddr_in6 *v6 = (struct sockaddr_in6 *)&storage;
    if (inet_pton(AF_INET, address, &v4->sin_addr) == 1) {
        v4->sin_family = AF_INET;
        v4->sin_len = sizeof *v4;
        addrLength = sizeof *v4;
    } else if (inet_pton(AF_INET6, address, &v6->sin6_addr) == 1) {
        family = AF_INET6;
        v6->sin6_family = AF_INET6;
        v6->sin6_len = sizeof *v6;
        addrLength = sizeof *v6;
    } else {
        return -2; // only numeric addresses; resolution happens in Swift
    }

    int fd = socket(family, SOCK_DGRAM, family == AF_INET ? IPPROTO_ICMP : IPPROTO_ICMPV6);
    if (fd < 0) return -3;

    uint8_t packet[64];
    memset(packet, 0, sizeof packet);
    size_t packetLength = sizeof packet;
    if (family == AF_INET) {
        struct icmp *icmp = (struct icmp *)packet;
        icmp->icmp_type = ICMP_ECHO;
        icmp->icmp_code = 0;
        icmp->icmp_id = htons(identifier);
        icmp->icmp_seq = htons(sequence);
        icmp->icmp_cksum = icmp_checksum(packet, packetLength);
    } else {
        struct icmp6_hdr *icmp6 = (struct icmp6_hdr *)packet;
        icmp6->icmp6_type = ICMP6_ECHO_REQUEST;
        icmp6->icmp6_code = 0;
        icmp6->icmp6_id = htons(identifier);
        icmp6->icmp6_seq = htons(sequence);
        // The kernel computes the ICMPv6 checksum for datagram sockets.
    }

    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (sendto(fd, packet, packetLength, 0, (struct sockaddr *)&storage, addrLength) < 0) {
        close(fd);
        return -4;
    }

    // The kernel hands every echo reply to every ICMP socket, so replies to other programs'
    // pings arrive here too: both the identifier and the sequence must match.
    int remaining = timeoutMs;
    while (remaining > 0) {
        struct pollfd pfd = { .fd = fd, .events = POLLIN };
        int ready = poll(&pfd, 1, remaining);
        if (ready == 0) break;
        if (ready < 0) { if (errno == EINTR) continue; close(fd); return -5; }
        uint8_t reply[256];
        ssize_t received = recv(fd, reply, sizeof reply, 0);
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        remaining = timeoutMs - (int)((now - start) / 1000000ULL);
        if (received <= 0) continue;
        if (family == AF_INET) {
            // Datagram ICMP sockets on Darwin deliver the IP header as well.
            size_t offset = 0;
            if ((size_t)received >= sizeof(struct ip)) {
                struct ip *ipHeader = (struct ip *)reply;
                if (ipHeader->ip_v == 4) offset = (size_t)ipHeader->ip_hl << 2;
            }
            if ((size_t)received < offset + 8) continue;
            struct icmp *icmp = (struct icmp *)(reply + offset);
            if (icmp->icmp_type == ICMP_ECHOREPLY && ntohs(icmp->icmp_id) == identifier && ntohs(icmp->icmp_seq) == sequence) {
                *outRTT = (double)(now - start) / 1e6;
                close(fd);
                return 0;
            }
        } else {
            if ((size_t)received < sizeof(struct icmp6_hdr)) continue;
            struct icmp6_hdr *icmp6 = (struct icmp6_hdr *)reply;
            if (icmp6->icmp6_type == ICMP6_ECHO_REPLY && ntohs(icmp6->icmp6_id) == identifier && ntohs(icmp6->icmp6_seq) == sequence) {
                *outRTT = (double)(now - start) / 1e6;
                close(fd);
                return 0;
            }
        }
    }
    close(fd);
    return 1;
}
