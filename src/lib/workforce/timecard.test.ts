import { describe, expect, it } from 'vitest';
import {
  computeTimecard,
  cutoffBetween,
  dedupePunches,
  groupPunchesByWorkDate,
  minutesToLabel,
  nightMinutes,
  parsePunchTimestamp,
  lateUndertimeHours,
  roundOtHours,
  shiftOnDate,
} from './timecard';
import { DEFAULT_PAY_RULES, type EmployeeRule, type Holiday, type ShiftRule } from './types';

const DAY_SHIFT: ShiftRule = {
  id: 'day',
  name: 'Day 7AM-4PM',
  startTime: '07:00',
  endTime: '16:00',
  breakStart: '12:00',
  breakMinutes: 60,
  halfDayMinHours: 5,
  otRounding: 'nearest_hour',
  crossesMidnight: false,
};

const NIGHT_SHIFT: ShiftRule = {
  ...DAY_SHIFT,
  id: 'night',
  name: 'Night 7PM-4AM',
  startTime: '19:00',
  endTime: '04:00',
  breakStart: '00:00',
  crossesMidnight: true,
};

const WORKER: EmployeeRule = { id: 'synthetic', payType: 'daily', otEligible: true, shift: DAY_SHIFT };

function day(punches: string[], options: { employee?: EmployeeRule; date?: string } = {}) {
  const date = options.date ?? '2026-10-05';
  const card = computeTimecard({
    employee: options.employee ?? WORKER,
    punches: punches.map(time => `${date} ${time}`),
    dateFrom: date,
    dateTo: date,
    rules: DEFAULT_PAY_RULES,
    holidays: [],
    overrides: [],
  });
  return card.days[0];
}

describe('client fixture cases (Day shift, nearest-hour rounding)', () => {
  it.each([
    { punches: ['06:47', '19:11'], days: 1, ot: 3, nd: 0, note: 'early arrival earns nothing' },
    { punches: ['07:37', '16:56'], days: 1, ot: 0, nd: 0, note: 'late: OT starts 16:37' },
    { punches: ['07:01', '11:59'], days: 0.5, ot: 0, nd: 0, note: 'under 5 hours' },
    { punches: ['07:59', '17:33'], days: 1, ot: 1, nd: 0, note: '34 min rounds to 1 hour' },
    { punches: ['15:41', '23:56'], days: 1, ot: 0, nd: 2, note: 'ND from 21:00, whole hours only' },
    { punches: ['07:37', '23:54'], days: 1, ot: 7, nd: 2, note: 'long day' },
  ])('$punches.0 -> $punches.1: $days day, $ot OT, $nd ND ($note)', ({ punches, days, ot, nd }) => {
    const result = day(punches);
    expect(result.exception).toBeNull();
    expect(result.daysCredit).toBe(days);
    expect(result.otHours).toBe(ot);
    expect(result.ndHours).toBe(nd);
  });

  it('collapses 07:05, 07:06, 17:24 to two punches', () => {
    const result = day(['07:05', '07:06', '17:24']);
    expect(result.punchMinutes.map(minutesToLabel)).toEqual(['07:05', '17:24']);
    expect(result.rawPunchCount).toBe(3);
    expect(result.exception).toBeNull();
    expect(result.daysCredit).toBe(1);
  });

  it('flags a single punch as an exception with no credit', () => {
    const result = day(['06:56']);
    expect(result.exception).toBe('single_punch');
    expect(result.daysCredit).toBe(0);
  });
});

describe('timecard rules', () => {
  it('credits zero for an odd punch count until overridden, but keeps the computed suggestion', () => {
    const result = day(['07:00', '12:00', '16:00']);
    expect(result.exception).toBe('missing_out_punch');
    expect(result.daysCredit).toBe(0);
    expect(result.computed.daysCredit).toBe(1);
  });

  it('flags punches for an employee without a shift', () => {
    const result = day(['07:00', '16:00'], { employee: { ...WORKER, shift: null } });
    expect(result.exception).toBe('no_shift');
    expect(result.daysCredit).toBe(0);
  });

  it('deducts the break only for the part of the lunch window that was covered', () => {
    expect(day(['07:00', '13:30']).workedMinutes).toBe(330);
    expect(day(['07:00', '12:30']).workedMinutes).toBe(300);
    expect(day(['07:00', '11:00']).workedMinutes).toBe(240);
  });

  it('records lateness for information only', () => {
    const result = day(['07:37', '16:56']);
    expect(result.lateMinutes).toBe(37);
    expect(result.daysCredit).toBe(1);
  });

  it('gives no OT to employees who are not OT eligible', () => {
    expect(day(['06:47', '19:11'], { employee: { ...WORKER, otEligible: false } }).otHours).toBe(0);
  });

  it('applies overrides over computed values and clears the exception count', () => {
    const card = computeTimecard({
      employee: WORKER,
      punches: ['2026-10-05 06:56'],
      dateFrom: '2026-10-05',
      dateTo: '2026-10-05',
      rules: DEFAULT_PAY_RULES,
      holidays: [],
      overrides: [{ workDate: '2026-10-05', daysCredit: 1, otHours: null, ndHours: null, reason: 'Forgot to punch out' }],
    });
    expect(card.days[0].daysCredit).toBe(1);
    expect(card.days[0].otHours).toBe(0);
    expect(card.summary.exceptions).toBe(0);
  });

  it.each([
    ['nearest_hour', 89, 1],
    ['nearest_hour', 90, 2],
    ['floor_hour', 119, 1],
    ['floor_half_hour', 100, 1.5],
    ['exact', 100, 1.67],
  ] as const)('%s rounds %i minutes to %f hours', (rounding, minutes, hours) => {
    expect(roundOtHours(minutes, rounding)).toBe(hours);
  });

  it('counts night minutes across midnight and the early-morning window', () => {
    expect(nightMinutes(20 * 60, 26 * 60, DEFAULT_PAY_RULES)).toBe(300);
    expect(nightMinutes(4 * 60, 8 * 60, DEFAULT_PAY_RULES)).toBe(120);
  });

  it('dedupes against the last kept punch', () => {
    expect(dedupePunches([0, 4, 8, 20], 5)).toEqual([0, 8, 20]);
  });
});

describe('night shifts', () => {
  const nightWorker: EmployeeRule = { ...WORKER, shift: NIGHT_SHIFT };

  it('assigns early-morning punches to the previous work date', () => {
    const { grouped } = groupPunchesByWorkDate(
      ['2026-10-05 18:55', '2026-10-06 04:10'].map(parsePunchTimestamp),
      NIGHT_SHIFT,
      5,
    );
    expect([...grouped.keys()]).toEqual(['2026-10-05']);
    expect(grouped.get('2026-10-05')!.map(minutesToLabel)).toEqual(['18:55', '04:10 (+1)']);
  });

  it('computes a full night with ND', () => {
    const card = computeTimecard({
      employee: nightWorker,
      punches: ['2026-10-05 18:55', '2026-10-06 04:10'],
      dateFrom: '2026-10-05',
      dateTo: '2026-10-06',
      rules: DEFAULT_PAY_RULES,
      holidays: [],
      overrides: [],
    });
    expect(card.days[0]).toMatchObject({ daysCredit: 1, otHours: 0, ndHours: 7, exception: null });
    expect(card.days[1].daysCredit).toBe(0);
  });
});

describe('odd punch setting', () => {
  const punches = ['06:28', '16:59', '21:07'];

  it('flags 3 punches for review by default', () => {
    expect(day(punches)).toMatchObject({ daysCredit: 0, otHours: 0, exception: 'missing_out_punch' });
  });

  it('counts first to last punch when set to first_last', () => {
    const card = computeTimecard({
      employee: WORKER,
      punches: punches.map(time => `2026-10-05 ${time}`),
      dateFrom: '2026-10-05',
      dateTo: '2026-10-05',
      rules: { ...DEFAULT_PAY_RULES, oddPunchMode: 'first_last' },
      holidays: [],
      overrides: [],
    });
    expect(card.days[0]).toMatchObject({ daysCredit: 1, otHours: 5, exception: null });
  });

  it('still flags a single punch either way', () => {
    const card = computeTimecard({
      employee: WORKER,
      punches: ['2026-10-05 06:56'],
      dateFrom: '2026-10-05',
      dateTo: '2026-10-05',
      rules: { ...DEFAULT_PAY_RULES, oddPunchMode: 'first_last' },
      holidays: [],
      overrides: [],
    });
    expect(card.days[0].exception).toBe('single_punch');
  });
});

describe('shift schedule (rotating shifts)', () => {
  const rotating: EmployeeRule = {
    ...WORKER,
    shift: NIGHT_SHIFT,
    shiftSchedule: [
      { effectiveFrom: '2000-01-01', shift: DAY_SHIFT },
      { effectiveFrom: '2026-10-07', shift: NIGHT_SHIFT },
      { effectiveFrom: '2026-10-09', shift: DAY_SHIFT },
    ],
  };

  it('uses the shift that starts on or before each date', () => {
    expect(shiftOnDate(rotating, '2026-10-06')?.id).toBe('day');
    expect(shiftOnDate(rotating, '2026-10-07')?.id).toBe('night');
    expect(shiftOnDate(rotating, '2026-10-08')?.id).toBe('night');
    expect(shiftOnDate(rotating, '2026-10-09')?.id).toBe('day');
    expect(shiftOnDate({ shift: DAY_SHIFT }, '2026-10-09')?.id).toBe('day');
  });

  it('splits the morning after a night shift between the night and the next day shift', () => {
    expect(cutoffBetween(NIGHT_SHIFT, NIGHT_SHIFT)).toBe(11 * 60 + 30);
    expect(cutoffBetween(NIGHT_SHIFT, DAY_SHIFT)).toBe(5 * 60 + 30);
    expect(cutoffBetween(DAY_SHIFT, NIGHT_SHIFT)).toBe(0);
  });

  it('computes a day week, a night week and the switch back without mixing punches', () => {
    const card = computeTimecard({
      employee: rotating,
      punches: [
        '2026-10-06 07:00', '2026-10-06 16:00',
        '2026-10-07 19:00', '2026-10-08 04:00',
        '2026-10-08 19:00', '2026-10-09 04:00',
        '2026-10-09 07:00', '2026-10-09 16:00',
      ],
      dateFrom: '2026-10-06',
      dateTo: '2026-10-09',
      rules: DEFAULT_PAY_RULES,
      holidays: [],
      overrides: [],
    });
    expect(card.days.map(result => [result.date, result.shift?.id, result.daysCredit, result.exception])).toEqual([
      ['2026-10-06', 'day', 1, null],
      ['2026-10-07', 'night', 1, null],
      ['2026-10-08', 'night', 1, null],
      ['2026-10-09', 'day', 1, null],
    ]);
    expect(card.days[1].ndHours).toBe(7);
    expect(card.summary.days).toBe(4);
  });

  it('keeps past days on the old shift after a change', () => {
    const before = day(['07:00', '16:00'], { employee: rotating, date: '2026-10-06' });
    expect(before).toMatchObject({ daysCredit: 1, exception: null });
    expect(before.shift?.id).toBe('day');
  });
});

describe('period summary', () => {
  const holidays: Holiday[] = [
    { date: '2026-10-02', name: 'Synthetic regular holiday', type: 'regular' },
    { date: '2026-10-03', name: 'Synthetic special day', type: 'special' },
  ];

  function period(employee: EmployeeRule, punches: string[]) {
    return computeTimecard({
      employee,
      punches,
      dateFrom: '2026-10-01',
      dateTo: '2026-10-07',
      rules: DEFAULT_PAY_RULES,
      holidays,
      overrides: [],
    }).summary;
  }

  it('totals days, OT, ND and holidays like the client attendance sheet', () => {
    const summary = period(WORKER, [
      '2026-10-01 06:47', '2026-10-01 19:11',
      '2026-10-02 07:00', '2026-10-02 16:00',
      '2026-10-03 07:01', '2026-10-03 11:59',
      '2026-10-06 15:41', '2026-10-06 23:56',
      '2026-10-07 06:56',
    ]);
    expect(summary).toMatchObject({
      days: 3.5,
      otHours: 3,
      ndHours: 2,
      regHolidays: 1,
      specialHolidaysWorked: 0.5,
      exceptions: 1,
      daysPresent: 4,
    });
  });

  it('pays no regular holiday when the employee has no credited day', () => {
    expect(period(WORKER, ['2026-10-01 07:00']).regHolidays).toBe(0);
  });

  it('gives fixed-pay staff every calendar day and no OT or regular holiday', () => {
    const summary = period({ ...WORKER, payType: 'fixed' }, ['2026-10-01 06:47', '2026-10-01 19:11']);
    expect(summary).toMatchObject({ days: 7, otHours: 0, regHolidays: 0 });
  });
});

describe('late and early-out rule (client note, Nov 27)', () => {
  const RULE = { ...DEFAULT_PAY_RULES, lateGraceMinutes: 10, earlyOutGraceMinutes: 10 };
  const withRule = (punches: string[], employee: EmployeeRule = WORKER) => computeTimecard({
    employee,
    // A time before noon on a night shift is the next morning.
    punches: punches.map(time => (employee.shift?.crossesMidnight && time < '12:00' ? `2026-10-06 ${time}` : `2026-10-05 ${time}`)),
    dateFrom: '2026-10-05',
    dateTo: '2026-10-05',
    rules: RULE,
    holidays: [],
    overrides: [],
  });

  it.each([
    { punches: ['07:15', '16:00'], late: 1, note: 'Jeffrey: 15 min late = 7 hours worked' },
    { punches: ['07:09', '16:00'], late: 0, note: '9 min late is inside the grace' },
    { punches: ['07:10', '16:00'], late: 1, note: '10 min late counts' },
    { punches: ['07:00', '15:50'], late: 1, note: 'out 10 min early' },
    { punches: ['07:00', '15:51'], late: 0, note: 'out 9 min early' },
    { punches: ['07:12', '15:45'], late: 2, note: 'late and early out' },
    { punches: ['08:20', '16:00'], late: 2, note: '1h 20m late takes the hours started' },
    { punches: ['06:45', '16:00'], late: 0, note: 'early arrival' },
  ])('$note', ({ punches, late }) => {
    expect(withRule(punches).days[0].lateHours).toBe(late);
  });

  it('is off until set, so existing payrolls are unchanged', () => {
    expect(day(['07:15', '15:30']).lateHours).toBe(0);
  });

  it('does not apply to half days or fixed-pay employees', () => {
    expect(withRule(['07:30', '11:00']).days[0]).toMatchObject({ daysCredit: 0.5, lateHours: 0 });
    expect(withRule(['07:30', '16:00'], { ...WORKER, payType: 'fixed' }).summary.lateHours).toBe(0);
  });

  it('is cleared by a manager override of the day', () => {
    const card = computeTimecard({
      employee: WORKER,
      punches: ['2026-10-05 07:30', '2026-10-05 16:00'],
      dateFrom: '2026-10-05',
      dateTo: '2026-10-05',
      rules: RULE,
      holidays: [],
      overrides: [{ workDate: '2026-10-05', daysCredit: 1, otHours: null, ndHours: null, reason: 'Excused' }],
    });
    expect(card.days[0].lateHours).toBe(0);
    expect(card.days[0].computed.lateHours).toBe(1);
  });

  it('works across midnight for night shifts', () => {
    const night = { ...WORKER, shift: NIGHT_SHIFT };
    expect(withRule(['19:20', '04:00'], night).days[0].lateHours).toBe(1);
    expect(withRule(['19:00', '03:40'], night).days[0].lateHours).toBe(1);
  });

  it('sums the period in the summary', () => {
    const card = computeTimecard({
      employee: WORKER,
      punches: ['2026-10-05 07:15', '2026-10-05 16:00', '2026-10-06 07:00', '2026-10-06 15:30'],
      dateFrom: '2026-10-05',
      dateTo: '2026-10-06',
      rules: RULE,
      holidays: [],
      overrides: [],
    });
    expect(card.summary.lateHours).toBe(2);
  });

  it('never takes more than a day', () => {
    expect(lateUndertimeHours(600, 600, RULE)).toBe(8);
  });
});
