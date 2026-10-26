# History and composer checks — 0.1.5 (6)

Install the APK over Nexasis-ni-AI Test without uninstalling or clearing data.
This development key/application ID matches the Test builds 0.1.2–0.1.4.
The original 0.1.1 package has separate private data; it is not migrated here.

1. Before updating, note a saved conversation title. After updating, the main
   screen intentionally shows New Chat. Open History and confirm that title.
2. Open a saved chat, then use New Chat. History must retain the saved exchange.
3. Type a prompt and attach an image; tap Clear (×). The editor and attachment
   must disappear. Repeat while dictation is active: old speech must not return.
4. Tap Send. The editor clears immediately. If inference fails, use Retry to
   repeat the saved request; the prompt does not need retyping.
5. With generation finished, leave using Android Back and reopen. Expect a
   blank New Chat, with the old exchange still available in History.
6. During generation switch apps, lock the screen or close the Activity.
   The foreground service should keep the request running; return to see it.
   Notification Cancel must still stop it. Merely switching apps does not reset
   a running chat. OS force-stop/process death/OEM restrictions remain limits.
7. If a process is killed during an image query, cold launch should retain the
   interrupted exchange in History with an incomplete/interrupted marker.

Automated checks cover semantic backup fallback, preservation of bad original
bytes, prevention of failed-load overwrites, loaded history with a blank initial
view, delayed dictation after Clear, immediate Send clearing and host-close
behavior during/after generation. Existing OCR/Retry/background tests remain.
No physical iQOO 15R was connected; these phone checks are still required.

History load errors now preserve the primary/backup and prevent new generation
from replacing unreadable history. This prevents one known loss path; it does
not establish what caused the previously reported loss or recreate deleted data.
