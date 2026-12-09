#include "week-start.h"

#include <langinfo.h>
#include <stdint.h>
#include <string.h>

/* glibc sometimes returns these two dates as the pointer value itself,
 * and sometimes as four bytes at a real address. 19971130 is a Sunday,
 * 19971201 is a Monday. Same pair GTK reads. */
static uint32_t
week_origin (void)
{
  const char *text = nl_langinfo (_NL_TIME_WEEK_1STDAY);
  uintptr_t bits = (uintptr_t) text;
  if (bits == 19971130 || bits == 19971201)
    return (uint32_t) bits;
  if (text == NULL || bits < 0x10000)
    return 19971201;
  uint32_t origin = 0;
  memcpy (&origin, text, sizeof origin);
  return origin;
}

static int
first_weekday_index (void)
{
  const char *text = nl_langinfo (_NL_TIME_FIRST_WEEKDAY);
  uintptr_t bits = (uintptr_t) text;
  if (bits >= 1 && bits <= 7)
    return (int) bits;
  if (text == NULL || text[0] == '\0')
    return 1;
  return (unsigned char) text[0];
}

int
letter_first_weekday (void)
{
  static int cached;

  if (cached != 0)
    return cached;

  int first_weekday = first_weekday_index ();
  if (first_weekday < 1 || first_weekday > 7)
    return 1;
  /* 0 = Sunday … 6 = Saturday, then 1 = Monday … 7 = Sunday. */
  int week_1stday = week_origin () == 19971130 ? 0 : 1;
  int sunday0 = (week_1stday + first_weekday - 1) % 7;
  cached = sunday0 == 0 ? 7 : sunday0;
  return cached;
}
