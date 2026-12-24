---
status: IN_REVIEW
documentType: PRD
phase: delivery
createdAt: 2026-12-20
updatedAt: 2026-12-20
related:
  - https://github.com/TokenCemetery/Grada/issues/270
---

# Automatic goal calibration and adaptive coaching

## Problem

New users choose a preset and review six goals before seeing Home. One seven-day sample can misrepresent a training routine. A fixed minimum can make a personal success look like a missed goal. Grada should recognize what someone already does and give them room to recover.

## Target users and scope

People with Apple Health history should see personal goals on day one. People with little history should see useful starting values and know what Grada is still learning. Returning users keep their goals, edits, card choices and history.

This replaces the first-run decisions in [#222](https://github.com/TokenCemetery/Grada/issues/222) and [#223](https://github.com/TokenCemetery/Grada/issues/223) and extends [#22](https://github.com/TokenCemetery/Grada/issues/22). Keep manual edits and presets in Settings. Exclude new data providers, new notification schedules, changes to Sleep Need physiology and automatic resets of existing goals.

## Goals and success metrics

| Outcome | Release check |
|---|---|
| Finish setup without guessing goals | Fresh-install UI tests reach Home with zero goal or profile questions |
| Use every available measurement | At each threshold, fixtures personalize that metric immediately. One sample short leaves only that metric learning when all others qualify |
| Coach without pressure | Report and notification fixtures produce zero missed-goal prompts for learning metrics. One strong week or poor recovery produces zero increases |

## Requirements

### FR-1 · First import and onboarding

Welcome → Health access → Calibration → Cards → Home.

Health access is its own step ([#295](https://github.com/TokenCemetery/Grada/issues/295)). It lists the kinds of data Grada reads and what each is for, and **Continue** brings up the Apple Health sheet. Grada then checks for readable data. If it finds some, setup goes on to Calibration. If not, the step says where to allow access and offers **Open Health App**, **Retry** and **Continue Without Data**. HealthKit doesn't say whether reading was allowed, so never state that access was denied.

Keep optional profile fields in Settings and use available Health profile values. Show real import progress, using a waiting message while the total is unknown. While the import runs, say that Grada is calibrating and show no goals, because they can still change ([#296](https://github.com/TokenCemetery/Grada/issues/296)). Show them once the attempt ends.

Wait for both the recent refresh and the full historical import across available sources. Finishing the most recent year alone cannot unlock Cards. Once complete, show every target, unit, frequency and status. Keep the summary visible until the user taps **Continue**. Never wait for future measurements.

An empty read ends the attempt with starting values and a neutral explanation. Avoid guessing whether access was denied. Retry when data becomes available. On failure, explain what stopped, offer Retry and allow continuing with available data after the failed attempt [assumed]. Resume interrupted imports from saved progress. Back navigation, relaunch and overlapping refreshes must preserve completed work without duplicate goals.

### FR-2 · Independent calibration

Count recent history before installation exactly like new data. Use completed local days through yesterday for activity and completed calendar weeks for weekly totals. Sleep uses completed nights. Count measured zeroes, exclude missing samples and never infer a workout-free week from absent coverage. For activity, use the median of all qualifying observations in the window, rounded to the metric's increment. For an even count, average the two middle observations before rounding.

| Metric | Window | Minimum | Statistic | While learning |
|---|---|---|---|---|
| Steps | 14 days | 7 measured days | Daily median | 7,500/day |
| Floors | 21 days | 10 measured days | Daily median | 10/day |
| Active energy | 14 days | 7 measured days | Daily median | 400 kcal/day |
| Sleep | 28 days | 4 nights ending on weekend days | Existing age-bounded Sleep Need | Existing 7 h fallback |
| Intensity minutes | 4 weeks | 3 qualifying weeks | Median weekly total | 150 min/week |
| Workouts | 6 weeks | 4 qualifying weeks | Median weekly count | 3/week |

Use Balanced for activity. Sleep has no preset. Show progress in the observation unit, e.g. “Learning · 2 of 3 weeks”. A person with five measured step days needs two more while those five remain in the window. A later import can fill the gap immediately.

### FR-3 · Goal ownership and history

Persist learning status across launches. Recheck after imports, promote each eligible activity metric once and begin weekly adaptation only after a full week at its new target. Sleep continues to follow Sleep Need. A manual edit ends pending calibration for that metric. A chosen preset does the same for the activity goals it replaces. Keep existing edit holds and sleep override expiry.

Apply changes from their effective date. Preserve earlier ratings and suppress negative judgments for provisional periods even after personalization. Preserve saved goals on upgrade or restore. Do not infer provisional status from a value matching Balanced.

### FR-4 · Personal targets and guidance

Allow activity goals below old minimums in calibration, editing and adaptation. Keep existing upper limits. A 60-minute personal week shows 60/60 as achieved everywhere, including reports and trends. Show 150 minutes separately as optional longer-term guidance in goal details. Never use guidance to trigger a reminder, score a miss or override a personal goal. Keep sleep bounds unchanged.

### FR-5 · Weekly coaching

Review each established activity goal on the existing local week boundary. A review is final, so on the first day of a week, reviews started by a background import or by midnight wait for late data until every source was read after noon ([#327](https://github.com/TokenCemetery/Grada/issues/327), [#334](https://github.com/TokenCemetery/Grada/issues/334)). From the second day on, a source that keeps failing no longer holds them. Opening the app or pulling to refresh imports, then reviews at once. Every review waits until running imports finish ([#329](https://github.com/TokenCemetery/Grada/issues/329)), and starts over if new data arrives while it reads ([#333](https://github.com/TokenCemetery/Grada/issues/333)). Only compare complete weeks at the same target. Insufficient coverage holds the goal and breaks a strong streak. A change starts a fresh streak.

| Week | Daily goal | Weekly goal | Response |
|---|---|---|---|
| Difficult | 0–2 days met | Below 70% | Ease by about 5% after each difficult week |
| Steady | 3–4 days met | 70% to below 100% | Hold |
| Strong | 5–7 days met | At least 100% | Recognize the first, consider a 3–5% increase after two consecutive strong weeks |

A single exceptional day cannot justify an increase. Hold increases during poor recovery. Avoid large jumps from rounding, especially two to three workouts. Never apply the same review twice. Sleep stays outside this loop.

### FR-6 · Supportive feedback

Keep status and reasons visible in Settings → Goals. Show actual progress while learning. Exclude provisional targets from missed ratings, catch-up advice, training pressure and behind-goal reminders across cards, calendar, reports, widgets and notifications. Keep unrelated feedback available. Use localized, accessible text and never rely on color alone.

- Learning — “We’re getting to know your routine. Keep going at your own pace.”
- Easier week — “Let’s take it a little easier this week. Your new goal is 7,500 steps a day.”
- First strong week — “You’ve been consistent this week. Let’s keep this pace.”
- Increase — “You’ve met your goal two weeks in a row. Let’s try 8,250 steps a day.”

## Open questions and assumptions

The windows and coaching thresholds are initial product choices to validate with synthetic histories. These delivery defaults are [assumed] and can be evaluated independently.

- Require seven observed days for a weekly total and for downward reviews of daily goals to avoid treating gaps as misses. For daily increases, five observed hits in each complete calendar week suffice even if the remaining days are missing. Count a workout day from recorded sessions. Use the existing step-data proxy for a zero only where workout history is present in the window. With no workout history, stay learning.
- Use one positive increment as the activity floor (250 steps, 1 floor, 10 kcal, 5 minutes, 1 workout). Round a measured zero median up to that floor. For increases choose the representable value nearest 5% within 3–5%, otherwise hold and leave larger changes to manual editing. For decreases round 95% to the nearest increment, holding if unchanged. Never force a jump.
- Use poor training readiness, a current body warning or a rest recommendation as a veto on increases. Missing recovery data alone is neutral. Verify with poor, normal and absent readings.
- Validate full, sparse, empty, interrupted and late imports, local week boundaries, overlapping refreshes, restored goals and small targets before release. Use on-device fixtures without collecting personal health data.

## Implementation issues

- [#271](https://github.com/TokenCemetery/Grada/issues/271) — Separate personal activity goals from long-term guidance
- [#272](https://github.com/TokenCemetery/Grada/issues/272) — Estimate each starting goal from its own history window
- [#273](https://github.com/TokenCemetery/Grada/issues/273) — Track learning goals until enough measurements arrive
- [#274](https://github.com/TokenCemetery/Grada/issues/274) — Show calibration through the full first import before card setup
- [#275](https://github.com/TokenCemetery/Grada/issues/275) — Ease difficult weeks and raise goals only after sustained success
- [#276](https://github.com/TokenCemetery/Grada/issues/276) — Keep coaching supportive while goals are learning or changing
