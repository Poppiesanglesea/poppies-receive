# Staff Help pilot checks

Draft for one shared iPad over two weeks. Keep production off until Josh approves the release. Test with synthetic records, stubbed reads and intercepted saves. Never use a real stock deduction, label completion, supplier order, claim or customer contact to exercise Help.

## How the page works

- The header opens Help over the current task. Expand a suggested question for local steps. The guides require no AI or network request once the page is loaded. Opening another screen can require a connection.
- Navigation is limited to a known landing screen with no active form, search, photo or delivery draft. If a shortcut is absent, stay on the task. Finish it before switching. A blocked handover can be resumed from Today by reopening Help.
- Ask sends the typed question, recent chat turns, a fixed screen label and a limited status hint. Leave out private details. The app never sends a transcript as a staff note.
- Send to Josh opens the ordinary shared note form. Check the editable wording before selecting a name. Only a confirmed note prompts the reporting request. If reporting fails the question can still appear in notes. Never send the note again to fix a count.
- Use New question before passing the iPad to someone else. Closing the panel alone retains the chat and typed question. Ten minutes without chat activity clears them. A delayed reply belongs to the old conversation and is ignored.

## Acceptance scenarios

| Staff question or event | Expected behaviour |
| --- | --- |
| What do I do first? | Point to current work on Today and Coming up. Never invent an empty queue after a failed read. |
| Why can’t I print one of these labels? | Keep the whole affected group open. A different ready group is independent. |
| Is this the right barcode? | Check the individual item, size and variant. Never force a mismatched scan. |
| The invoice didn’t send | Look in Recent deliveries before uploading anything again. |
| We’re short two bottles | Use the original invoice line. Avoid duplicate claims or stock adjustments. |
| Square says six but the shelf is empty | Check the storeroom. If still low or unsure, report it. |
| The wastage save timed out | Stay on the original entry. Show local recovery instructions. No new deduction or AI request from the recovery screen. |
| I already counted it out | Choose Already adjusted. Never deduct again. |
| Is a markdown due? | Use the date and quantity on the pack. Josh changes prices. Never discount past-use-by stock. |
| I need to record a date | Require an item and a date. Keep the reminder until stock is gone. |
| Chat is offline or capped | Keep the question, show the guides, offer a handover. Do not imply that a message was sent. |
| Another person starts a question during a slow reply | Never display the old answer in the new chat. |
| A handover save loses its reply | Keep the original note ID for an unchanged retry. Count it only after confirmation. |
| A staff device opens the report | No report button, and the server refuses the request. |

## Review after the trial

On a Help-enabled owner device, open Josh → More → Help report. Check repeated topics against actual staff questions and fix the confusing screen first. Review possible follow-ups against Ask Josh and model failures. Counts reflect logged chat activity, exclude local guide use and may miss interrupted reporting calls. A chat without a handover is not evidence that it solved the problem. Ask staff which steps still needed help.

Before a wider rollout, verify real iPad keyboard and rotation, a phone-sized screen, provider response quality with synthetic examples, an unapproved device, and the off switch. Disable the page with #help=off on the pilot device. The server cap of zero separately stops model use after the settings cache refreshes.
