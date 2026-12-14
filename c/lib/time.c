/* AsmOS libc — time.h (шаг 29). Часы CMOS — местное время; time()
 * считает секунды с 1970-01-01 так, будто это UTC (поясов в AsmOS нет). */
#include <asmos.h>
#include <time.h>

static int is_leap(int y) { return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0; }
static const short month_days[12] = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };

static long days_from_civil(int y, int m, int d)   /* m = 1..12 */
{
    long days = 0;
    int i;
    for (i = 1970; i < y; i++)
        days += is_leap(i) ? 366 : 365;
    for (i = 1; i < m; i++)
        days += month_days[i - 1] + (i == 2 && is_leap(y));
    return days + d - 1;
}

time_t time(time_t *t)
{
    struct asmos_datetime dt;
    time_t r;
    sys_datetime(&dt);
    r = days_from_civil(dt.year, dt.month, dt.day) * 86400L
        + dt.hour * 3600L + dt.minute * 60L + dt.second;
    if (t)
        *t = r;
    return r;
}

clock_t clock(void) { return (clock_t)sys_time(); }

struct tm *gmtime(const time_t *t)
{
    static struct tm tm;
    long s = *t, days = s / 86400;
    int y = 1970, m = 0;
    s %= 86400;
    tm.tm_hour = s / 3600;
    tm.tm_min = s / 60 % 60;
    tm.tm_sec = s % 60;
    tm.tm_wday = (days + 4) % 7;        /* 1970-01-01 — четверг */
    while (days >= (is_leap(y) ? 366 : 365)) {
        days -= is_leap(y) ? 366 : 365;
        y++;
    }
    tm.tm_yday = days;
    while (days >= month_days[m] + (m == 1 && is_leap(y))) {
        days -= month_days[m] + (m == 1 && is_leap(y));
        m++;
    }
    tm.tm_year = y - 1900;
    tm.tm_mon = m;
    tm.tm_mday = days + 1;
    tm.tm_isdst = 0;
    return &tm;
}

struct tm *localtime(const time_t *t) { return gmtime(t); }

time_t mktime(struct tm *tm)
{
    return days_from_civil(tm->tm_year + 1900, tm->tm_mon + 1, tm->tm_mday) * 86400L
           + tm->tm_hour * 3600L + tm->tm_min * 60L + tm->tm_sec;
}
