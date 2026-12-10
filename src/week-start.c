#include "week-start.h"

#include <langinfo.h>
#include <stddef.h>
#include <stdint.h>

/* _NL_TIME_WEEK_1STDAY is a number carried in the pointer itself, never an
 * address: read it the way GTK does (the low 32 bits). 19971130 is a
 * Sunday, 19971201 a Monday. Dereferencing it crashes on some locales. */
static uint32_t
week_origin (void)
{
  union {
    const char *string;
    uint32_t word;
  } info;
  info.string = nl_langinfo (_NL_TIME_WEEK_1STDAY);
  if (info.word == 19971130 || info.word == 19971201)
    return info.word;
  return 19971201;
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
