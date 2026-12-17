# Today's Schedule

The Home card reads Android CalendarContract event **instances** for the current local day, including recurring occurrences and all-day events. It asks for `READ_CALENDAR` only when the user selects **Connect calendar**. Refresh reads without prompting again. Disconnect clears in-memory events and stops reads; Android permission can be revoked in device Settings.

Calendar titles and times stay on the device. They are not passed to clothing analysis or Gemini. iOS and platforms without the Android channel show an unsupported state. `CalendarService` provides the boundary for future local outfit context.
