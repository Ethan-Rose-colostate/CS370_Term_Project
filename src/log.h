#ifndef LOG_H
#define LOG_H

enum log_level { L_INFO, L_WARN, L_ERROR };

/* Writes "LEVEL tag: message" to stderr. Preserves errno. */
void log_msg(enum log_level lvl, const char *tag, const char *fmt, ...)
	__attribute__((format(printf, 3, 4)));

/*
 * Appends "YYYY-MM-DD HH:MM tag: message" to data/alerts.log with one
 * O_APPEND write, fsyncs it, and logs "NOTIFY tag: message" to stderr. Every
 * failure is logged. Returns 0 if the line reached the file, else -1.
 * Preserves errno.
 */
int notify_alert(const char *tag, const char *fmt, ...)
	__attribute__((format(printf, 2, 3)));

#endif
