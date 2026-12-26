# Email to NASA Earthdata about storing GIBS tiles offline

Send to **earthdata-support@nasa.gov** (the address the GIBS documentation gives for questions).
Fill in your name; nothing else needs changing.

---

**Subject:** GIBS imagery cached for offline use in a free iPhone app

Hello,

I'm building a free iPhone app for airline passengers (Flight Tracker, open source:
https://github.com/Danmann-tech/FlightTracker-FR955). It shows the aircraft's position on a map
during the flight, when the phone is in flight mode and has no internet.

Before each flight the app downloads GIBS tiles for that trip and keeps them on the phone until a week
after the flight:

- BlueMarble_NextGeneration (EPSG:3857, levels 4–8) for a corridor 400 km either side of the route:
  about 2,000 tiles for a long-haul flight such as Sydney–Santiago, 100–500 for shorter ones.
- Landsat_WELD_CorrectedReflectance_TrueColor_Global_Annual (2000-12-01, levels 9–12) for 100 km
  around the departure and arrival airports: about 770 tiles per airport.
- The app also includes a 4096 × 2048 version of BlueMarble_NextGeneration and VIIRS_Black_Marble
  (2016) as the texture of a 3D globe.

Tiles are requested a few at a time by iOS's background download service, by default only over Wi-Fi,
with a User-Agent of "FlightTracker-iOS", only once per trip, and tiles shared by trips are reused. The app shows the acknowledgement "We acknowledge the use
of imagery provided by services from NASA's Global Imagery Browse Services (GIBS), part of NASA's
Earth Science Data and Information System (ESDIS)" in its data credits, and "Imagery: NASA GIBS" on
the map.

Could you confirm that this use is acceptable, in particular storing the tiles on the device for offline
use and including the two globe images in the app? If you would like the app to work differently
(fewer tiles, a different endpoint, a rate limit, or a different credit line), I'm happy to change it.

Thank you,
[Your name]
