# How we write Ianitor's text

Ianitor is used by technicians in many countries. Many of them read English as a second language, and some read our
text through a translator. Some steps in Ianitor destroy the data on a disk or change how a PC starts. A step that is read wrongly
can lose a person's files.

So we write plain English. The rules below come from ASD-STE100 Simplified Technical English (STE), the standard for
aircraft maintenance manuals. We use its writing rules. We do not use its dictionary, because it has no words for
software.

The same rules apply to the text in the windows (labels, buttons, messages) and to the text files on the stick.

## Who reads what

| Reader | Files | Rules |
|---|---|---|
| Users: people who build a stick and technicians who use it | `README.md`, `docs\`, the text in the windows, the text files on the stick | All the rules |
| Builders and developers | `CLAUDE.md`, `dev\`, the `README.md` and notes in the tool folders (`owntools\`, `wifi\`, `theming\` and so on), `BUILD-NOTES.md` | Rules 1 to 7 and the terms. Sentences can be longer (rule 2) |
| Other makers | licence texts, sources we ship (`recuperabit\engine\`) | Not ours: do not change them |

## The rules

### 1. Write for a reader with weak English

Write as if the reader has a dictionary and a translator open beside your text. Use one meaning for one word. Do not
use idioms, jokes or wordplay in user text.

### 2. Keep sentences short

- A step in a procedure: 20 words or fewer.
- A description in user text: 25 words or fewer.
- A developer note: try for 25; more than 35 is too long.

If a sentence holds three facts, make a list.

### 3. One step, one action

Write a procedure as numbered steps. Start each step with a command (the imperative). Put one action in each step,
unless the reader does two actions at the same time.

<!-- vale off -->
| Do not write | Write |
|---|---|
| You will then want to press **Build Ianitor**, after which the run starts. | Press **Build Ianitor**. |
| The stick letter must be typed and then the write can start. | 1. Type the stick's letter. 2. Press **Write**. |
<!-- vale on -->

### 4. Say who does it

In a procedure, use the active voice. Say who does the action: the reader, the builder or the tool.

<!-- vale off -->
| Do not write | Write |
|---|---|
| The hash is checked. | The builder checks the hash. |
| The drivers are loaded when the PE starts. | The PE loads the drivers when it starts. |
<!-- vale on -->

In a description, the passive is permitted when nobody needs to know who does the action.

### 5. One name for one thing

Use the names in [Terms](#terms) below, the same way in every file and every window. Write a button or a label
exactly as the window shows it, in bold: **Use this folder**, **Build Ianitor**, **Open the log**.

### 6. Use the short, common word

<!-- vale off -->
| Do not write | Write |
|---|---|
| utilize | use |
| in order to | to |
| commence | start |
| prior to | before |
| obtain | get |
| require | need |
| ensure | make sure |
| facilitate, assist | help |
| approximately | about |
| sufficient | enough |
| is able to | can |
<!-- vale on -->

### 7. Say it plainly

<!-- vale off -->
Do not make the reader guess. Do not write *should*, *may*, *might*, *simply* or *just*. Give a command, or write
*must*. If the reader can choose, write *(optional)*. If something is not certain, say what is not certain.
<!-- vale on -->

### 8. Put a warning before the step

A step that destroys data, or can stop a PC from starting, has a warning **before** it. Start the warning with a
command. Then give the reason. Use GitHub's warning block in Markdown:

```markdown
> [!WARNING]
> Make sure that you chose the correct stick. Writing erases all the data on it, and you cannot get it back.
```

In a window, the same warning comes before the button, with the amber colour and an icon.

Use `> [!NOTE]` for useful information that is not a risk. Do not use the other GitHub blocks.

### 9. No job numbers in user text

<!-- vale off -->
Numbers such as 1185A or 1462A-1467A are for us. Put them in the commit message, or in `dev\`. Users cannot use them.
<!-- vale on -->

### 10. Words that are hard to translate

<!-- vale off -->
| Do not write | Write |
|---|---|
| a Windows | a Windows installation |
| put it on again | install it again |
| this PC's own Windows | the Windows on this PC |
<!-- vale on -->

The builder window uses "this PC's own Windows" as a name for one choice. That use is correct: write it in bold, as a
label (rule 5).

### 11. Keep the readers apart

User text tells a user what to do. Developer text tells how the code works. Do not mix them in one section. When a
user page needs a developer fact, link to the developer page.

## Terms

<!-- vale off -->
| Use | Do not use | What it is |
|---|---|---|
| Ianitor | | the project |
| IanitorPE | Ianitor PE, Ianitor-PE | the rescue stick |
| the builder | | the window that makes IanitorPE |
| the work folder | | the folder for downloads, the build and the logs |
| the stick | the USB-stick, the key | the USB stick with IanitorPE |
| Windows PE | WinPE (in text) | Microsoft's small Windows that IanitorPE is built on |
| RodaPE | | the desktop of IanitorPE |
| Disk Generalmajor | Disk General | the disk tool |
| Viper (disk wiper) | Footgun | the tool that destroys all the data on a disk |
| Litmus (fake drive check) | | the check for fake USB sticks and SD cards |
| Salvage (recover formatted disk) | | the tool that gets files back from a formatted disk |
| Effigi | | the tool that copies a failing disk to a new one |
| TestDisk-I, PhotoRec-I | | our builds of TestDisk and PhotoRec, with our windows |
| PEroxide dejunker | | the cleaner, built on BleachBit |
| Wi-Fi | wifi, WiFi | (Microsoft's own name "Native WiFi" is correct) |
| BitLocker | Bitlocker | |
| email | e-mail | |
<!-- vale on -->

The first time a tool name comes in a text, give its job in brackets: "Viper (disk wiper)". After that, the name
alone is enough.

## Commit messages

Start with the part of Ianitor that the commit changes, then a colon, then what changed:

```text
builder: Folders first, and nothing written before the work folder is chosen
TestDisk-I: Mend the MFT button (1553A)
```

The part is a tool name (`Virus scan`, `TestDisk-I`), `builder`, `dev`, `docs`, `tools` or `README`. Job numbers go
in brackets at the end. A release commit is `Release Ianitor <version> (tag <tag>)`.

## How the check works

[Vale](https://vale.sh) checks the rules that a program can check. Its settings are in `.vale.ini`, and our rules are
in `.vale\styles\Ianitor\`.

- On a pull request that changes Markdown, the **Docs style** workflow runs Vale. It adds a note to each changed line
  that breaks a rule.
- The check never stops a merge. A note is a warning or a suggestion, not an error.
- Vale does not check the text in code blocks or in `code`.
- To check on your own PC, get Vale from vale.sh. Then run `vale README.md` in the repository folder.
- When a name changes, add it to the table above and to `.vale\styles\Ianitor\Terms.yml`.
- To show a bad example in a page (as this page does), put `<!-- vale off -->` before it and `<!-- vale on -->`
  after it.

Vale cannot see if a procedure uses the active voice, or if each step has one action. A reviewer checks those.
