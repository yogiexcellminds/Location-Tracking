# Google Play listing

## App name

Track Sales

## Short description

Records work routes, trips and distance for sales and service engineers.

## Full description

Track Sales records the routes that sales and service engineers travel for work. It is an employee location tracking app: engineers use it with an account from their organisation, and the organisation can see their trips, and their live position while tracking is on.

HOW IT WORKS
• Tap Start tracking when your work trip begins, and choose driving, walking or running. A new trip is created automatically.
• Your route is recorded while you travel, also when the screen is off or the app is closed.
• Tap Stop tracking when you finish. The trip is saved with its distance and duration.

FOR ENGINEERS
• See your own trips on a map, with activity type, distance and duration
• Find trips by date, give them a name and add photos
• Share a finished walk or run as a picture, if you choose to
• Keep recording without a connection: trips are stored encrypted on the phone and uploaded later
• Choose how often your location is recorded, from every 5 seconds to every 5 minutes
• See at a glance whether tracking is on, interrupted or off, and what needs fixing

FOR THE ORGANISATION
Administrators see all engineers, and managers see the engineers of their own regions, in this app and in a web portal. They see live positions while tracking is on, trips, routes on a map, distance reports, and alerts when tracking is interrupted, for example because GPS was turned off.

YOUR LOCATION AND PRIVACY
• Track Sales collects precise location data to record your work route, show your position to your organisation, measure the distance you travel and tell your organisation when tracking is interrupted, even when the app is closed or not in use.
• This happens only between Start tracking and Stop tracking, or until you sign out.
• A notification is shown the whole time tracking is on. The app cannot track in secret.
• You are asked to agree before the app requests your location.
• The app shows no ads.

WHAT YOU NEED
• An account created by your organisation. You cannot register in the app.
• Android 8.0 or newer, with GPS
• Location permission set to "Allow all the time", so that recording continues when the screen is off

Track Sales is only for tracking work travel of an organisation's own employees, with their knowledge. It must not be used to track anyone else.

---

# Answers for the Play Console forms

## Background location

Feature: Work route recording

Track Sales records the route an engineer travels for work, so that their organisation can see the trip and its distance. The engineer taps Start tracking at the beginning of a work trip and Stop tracking at the end. In between, the phone is usually in a pocket or a vehicle holder with the screen off or another app open. Without background location the route would have gaps and the distance would be wrong. Location is never collected outside a trip, and a notification is shown the whole time.

## Foreground service, type location

The engineer starts it by tapping Start tracking, and it ends with Stop tracking or sign out. It records the work route and shows a notification the whole time. If it were delayed or interrupted, part of the route and its distance would be missing and could not be recovered.

## Precise location

The app measures the distance travelled and draws the route on roads and footpaths. Approximate location is too coarse for either. The location button does not fit, because recording goes on for the whole trip with the screen off.

## Instructions for the reviewer

Sign in with the account given here. Read the location notice, agree, and allow location "While using the app" and then "All the time". Tap Start tracking, confirm, and choose a travel mode if asked. The route is recorded with a notification until you tap Stop tracking. Finished trips are under Trips. Accounts are created by the organisation; there is no registration in the app.
