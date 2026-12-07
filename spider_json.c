#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <sys/socket.h>

static int fetch_http_bytes(const char *ip_str, const char *host_hdr, const char *path) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_family = AF_INET;
    addr.sin_port = htons(80);
    if (inet_pton(AF_INET, ip_str, &addr.sin_addr) != 1) {
        close(fd);
        return -1;
    }

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        close(fd);
        return -1;
    }

    char req[512];
    int req_len = snprintf(
        req, sizeof(req),
        "GET %s HTTP/1.0\r\nHost: %s\r\nUser-Agent: ZedBoardSpiderC/0.1\r\nConnection: close\r\n\r\n",
        path, host_hdr
    );
    if (req_len <= 0 || req_len >= (int)sizeof(req)) {
        close(fd);
        return -1;
    }

    int sent = 0;
    while (sent < req_len) {
        ssize_t n = send(fd, req + sent, (size_t)(req_len - sent), 0);
        if (n <= 0) {
            close(fd);
            return -1;
        }
        sent += (int)n;
    }

    char buf[2048];
    int total = 0;
    while (total < 65536) {
        ssize_t r = recv(fd, buf, sizeof(buf), 0);
        if (r <= 0) break;
        total += (int)r;
    }

    close(fd);
    return total;
}

static int send_udp_json(const char *target_ip, unsigned short port, const char *json_str) {
    int sock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sock < 0) return -1;

    struct sockaddr_in dst;
    memset(&dst, 0, sizeof(dst));
    dst.sin_family = AF_INET;
    dst.sin_port = htons(port);
    if (inet_pton(AF_INET, target_ip, &dst.sin_addr) != 1) {
        close(sock);
        return -1;
    }

    size_t len = strlen(json_str);
    ssize_t s = sendto(sock, json_str, len, 0, (struct sockaddr *)&dst, sizeof(dst));
    close(sock);
    return (s == (ssize_t)len) ? 0 : -1;
}

int main(void) {
    const char *target_ip = "192.168.4.1";
    unsigned short target_port = 5555;

    const char *web_ip = "93.184.216.34";
    const char *web_host = "example.com";
    const char *web_path = "/";

    int bytes_read = fetch_http_bytes(web_ip, web_host, web_path);
    char json_out[512];

    if (bytes_read < 0) {
        snprintf(
            json_out, sizeof(json_out),
            "{\"host\":\"%s\",\"path\":\"%s\",\"status\":\"error\",\"bytes_read\":0}\n",
            web_host, web_path
        );
    } else {
        snprintf(
            json_out, sizeof(json_out),
            "{\"host\":\"%s\",\"path\":\"%s\",\"status\":\"ok\",\"bytes_read\":%d}\n",
            web_host, web_path, bytes_read
        );
    }

    send_udp_json(target_ip, target_port, json_out);
    printf("JSON: %s", json_out);
    fflush(stdout);
    return 0;
}
