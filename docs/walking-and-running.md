# Routes of walking and running

GPS errs by about as much as a person on foot moves between two points. So walking and running have
rules of their own. Driving, and trips of older apps that did not say how the engineer travelled,
are calculated and drawn as before; `backend/tests/test_driving_unchanged.py` holds that in place.

| | Before | After |
|---|---|---|
| Walking | ![](walking-and-running/walking-before.png) | ![](walking-and-running/walking-after.png) |
| Running | ![](walking-and-running/running-before.png) | ![](walking-and-running/running-after.png) |

Simulated trips with the same points in both columns: a wrong first point, three jumps, stretches
with 28 to 48 m error, and for walking a 15-minute halt and a lost signal. The true lengths are
1.78 km and 2.75 km, of which about 0.2 km of the walk and 0.1 km of the run were without signal.

## How it works

1. **The phone** reads GPS about once a second and saves the most accurate reading of each interval
   (`BestReading` in Kotlin and Swift). Android may deliver readings in groups of half an interval,
   so that the processor can sleep; the live map is that much later.
2. **The server** decides which points count (`services/foot.py`). A point must be reachable at the
   mode's top speed plus the accuracies of both points. Three rejected points in a row that agree
   with each other are accepted, with a gap before them. A wrong start is removed. Two minutes in
   one place is standing still and adds nothing.
3. **Distance** is added up between accepted points as they were recorded, never along the smooth line.
4. **Every map** draws the same smooth line (`services/smoothing.py`), calculated when a route is
   opened. It is not stored. Road matching starts from it as well.

Recorded points are never changed. One that is not used has a reason: `IMPLAUSIBLE_SPEED`,
`INACCURATE_START`, `POOR_ACCURACY`, `MOCK_LOCATION`, `FUTURE_TIMESTAMP` or `DUPLICATE_TIMESTAMP`.

## Settings

In the portal under Admin, Tracking settings:

| Setting | Default |
|---|---|
| Interval on foot (5 or 10 s). Engineers cannot change it; their own choice is for driving | 10 s |
| Fastest walking speed | 11 km/h |
| Fastest running speed | 25 km/h |
| Silence that breaks the route (dashed line, no distance) | 90 s |

## Good to know

- With a limit of 90 seconds, a walk with many signal losses shows less distance than was walked.
- A bus or car ride in Walking mode is mostly rejected and shown as a gap.
- Distances of trips from before this change stay as they are. Their lines are drawn smoothly.
- Walking slowly around within about 40 m can count as standing still if the phone reports no speed.
- With poor GPS all the time (30 to 50 m), simulated distances are up to about 20% too long, most at
  5 seconds. In the open they are within 3%.

## Field test

On at least two brands of Android phone and an iPhone. Compare route and distance with the real path.
Pass: no random jumps, distance within 10% in the open, and real signal gaps are dashed.

- [ ] Walk 1 km in the open
- [ ] Run 1 km in the open
- [ ] Walk between tall buildings or under trees
- [ ] Walk indoors for 5 minutes, then go outside
- [ ] Stand still for 15 minutes
- [ ] Walk with the screen locked and the phone in a pocket
- [ ] Walk with mobile data off, then turn it on
- [ ] Walk for 1 hour and record battery use: once at 10 s, once at 5 s, and once with version 0.9.0
      at its 1 minute, starting from the same charge
