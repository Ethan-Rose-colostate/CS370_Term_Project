#define _POSIX_C_SOURCE 200809L

#include "log.h"

#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

#define LOG_LINE_MAX	512
#define NOTIFY_TAG_MAX	64
#define ALERTS_PATH	"data/alerts.log"

static const char *const level_names[] = {
	[L_INFO] = "INFO",
	[L_WARN] = "WARN",
	[L_ERROR] = "ERROR",
};

/* Local time to the minute, or a placeholder if the clock can't be read. */
static void format_stamp(char *buf, size_t len)
{
	time_t now = time(NULL);
	struct tm tm;

	if (now == (time_t)-1 || !localtime_r(&now, &tm) ||
	    strftime(buf, len, "%Y-%m-%d %H:%M", &tm) == 0)
		snprintf(buf, len, "----------------");
}

void log_msg(enum log_level lvl, const char *tag, const char *fmt, ...)
{
	int saved = errno;
	char stamp[32];
	char line[LOG_LINE_MAX];
	size_t len, off = 0;
	va_list ap;
	int n;

	format_stamp(stamp, sizeof stamp);
	n = snprintf(line, sizeof line, "%s %s %s: ", stamp, level_names[lvl], tag);
	if (n < 0)
		goto out;
	len = (size_t)n < sizeof line ? (size_t)n : sizeof line - 1;
	va_start(ap, fmt);
	n = vsnprintf(line + len, sizeof line - len, fmt, ap);
	va_end(ap);
	if (n > 0)
		len += (size_t)n < sizeof line - len ? (size_t)n : sizeof line - len - 1;
	/* Truncated lines still end in a newline. */
	if (len > sizeof line - 2)
		len = sizeof line - 2;
	line[len++] = '\n';

	/*
	 * One write per line so lines from the parent and child don't interleave.
	 * stderr is our only log sink; if it fails there is nowhere to report it.
	 */
	while (off < len) {
		ssize_t w = write(STDERR_FILENO, line + off, len - off);

		if (w < 0) {
			if (errno == EINTR)
				continue;
			break;
		}
		off += (size_t)w;
	}
out:
	errno = saved;
}

int notify_alert(const char *tag, const char *fmt, ...)
{
	int saved = errno;
	char stamp[32];
	char msg[LOG_LINE_MAX];
	char line[LOG_LINE_MAX];
	char ntag[NOTIFY_TAG_MAX];
	va_list ap;
	ssize_t w;
	int fd = -1, ret = -1;
	int n;

	va_start(ap, fmt);
	n = vsnprintf(msg, sizeof msg, fmt, ap);
	va_end(ap);
	if (n < 0) {
		log_msg(L_ERROR, "alert", "format failed for tag %s", tag);
		goto out;
	}

	n = snprintf(ntag, sizeof ntag, "NOTIFY %s", tag);
	if (n < 0 || (size_t)n >= sizeof ntag)
		log_msg(L_WARN, "alert", "tag %s truncated", tag);
	log_msg(L_INFO, ntag, "%s", msg);

	format_stamp(stamp, sizeof stamp);
	n = snprintf(line, sizeof line, "%s %s: %s\n", stamp, tag, msg);
	if (n < 0) {
		log_msg(L_ERROR, "alert", "line format failed");
		goto out;
	}
	if ((size_t)n >= sizeof line) {
		log_msg(L_WARN, "alert", "line truncated to %zu bytes", sizeof line - 1);
		n = (int)(sizeof line - 1);
		line[n - 1] = '\n';
	}

	fd = open(ALERTS_PATH, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0644);
	if (fd < 0) {
		log_msg(L_ERROR, "alert", "open %s failed (errno=%d)", ALERTS_PATH, errno);
		goto out;
	}
	/* One write so concurrent writers can't split the line; never retried. */
	do
		w = write(fd, line, (size_t)n);
	while (w < 0 && errno == EINTR);
	if (w < 0) {
		log_msg(L_ERROR, "alert", "write %s failed (errno=%d)", ALERTS_PATH, errno);
		goto out;
	}
	if (w != n) {
		log_msg(L_ERROR, "alert", "short write to %s (%zd of %d bytes)",
			ALERTS_PATH, w, n);
		goto out;
	}
	if (fsync(fd) < 0) {
		log_msg(L_ERROR, "alert", "fsync %s failed (errno=%d)", ALERTS_PATH, errno);
		goto out;
	}
	ret = 0;
out:
	if (fd >= 0 && close(fd) < 0) {
		log_msg(L_ERROR, "alert", "close %s failed (errno=%d)", ALERTS_PATH, errno);
		ret = -1;
	}
	errno = saved;
	return ret;
}
