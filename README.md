<p align="center"><img src="docs/banner.png" alt="Latex-Copilot" width="440"></p>

# Latex-Copilot

An Overleaf-style LaTeX editor that runs on your own computer, with Claude built in. You can also use other LLMs, and choose the LaTeX compiler.
You get your project's files, the source and the compiled PDF side by side, plus a chat with Claude that can read and edit the whole project.
You can also draw on the PDF and pin comments to it, and Claude makes the matching changes in the `.tex` files.
No LaTeX source? Import a PDF, and Claude rebuilds it as an editable LaTeX document.

![Latex-Copilot](docs/screenshot.png)

## Install

You copy one line into a window and press Enter. The installer does the rest, and asks before it installs anything.

**On a Mac**

1. Open **Terminal**: press **⌘ Space**, type `Terminal`, and press **Return**.
2. Copy this line, paste it into Terminal (**⌘ V**), and press **Return**:
   ```bash
   curl -fsSL https://github.com/Vitex-Lucens/LaTeX_Copilot/releases/latest/download/install.sh | bash
   ```
3. Answer its questions. Pressing **Return** takes the suggested answer. When it asks for your password, type the one you use to log in to your Mac, then press **Return**. Nothing shows as you type; that's normal.

**On Windows 10 or 11**

1. Open **PowerShell**: press the **Windows** key, type `PowerShell`, and press **Enter**.
2. Copy this line, paste it into PowerShell (right-click, or **Ctrl+V**), and press **Enter**:
   ```powershell
   irm https://github.com/Vitex-Lucens/LaTeX_Copilot/releases/latest/download/install.ps1 | iex
   ```
3. Answer its questions. Pressing **Enter** takes the suggested answer. If Windows asks whether to allow an app to make changes, choose **Yes**.

**On Linux (or WSL):** run `curl -fsSL https://github.com/Vitex-Lucens/LaTeX_Copilot/releases/latest/download/install.sh | bash` in a terminal.

When it's done, it offers to start Latex-Copilot. After that, start it from its app icon: **Launchpad** or **Spotlight** on a Mac, the **Start menu** or the desktop on Windows, or the applications menu on Linux.

**What it asks**

- **Which AI you'll use.** Choose **Claude** to use your Claude account (Pro, Max, Team or Enterprise). The installer then installs Claude Code, Anthropic's free program that connects Latex-Copilot to the account, and opens Claude's sign-in page. Or choose **another AI**: ChatGPT, Gemini, Mistral, DeepSeek, OpenRouter, or a model on your own computer. Nothing more is installed for those; you connect it in Latex-Copilot, as below.
- **Which TeX**, if you don't have one yet. TeX is what turns LaTeX into a PDF.
  - **Quick** (suggested): Tectonic. It's about 25 MB and needs no password. It downloads what each document needs the first time that document compiles, so the first compile takes a minute.
  - **Full**: MacTeX on a Mac (a 6 GB download), TeX Live on Linux (about 1 GB), or MiKTeX on Windows. This is the standard TeX, and it works offline.
- Whether to install anything else that's missing: **Python** (Latex-Copilot is written in it) and **Ghostscript** (to import PDFs).

You don't need Homebrew or any other developer tools. Everything is downloaded from its makers, and checked before it runs:

| | macOS | Ubuntu, Debian, WSL | Windows |
|---|---|---|---|
| **Python 3.10+** | python.org's installer (or Homebrew, if you have it) | apt | winget, or python.org's installer |
| **TeX**, Quick | Tectonic, from its GitHub releases | Tectonic | Tectonic |
| **TeX**, Full | MacTeX, from tug.org | TeX Live, from apt | MiKTeX and Strawberry Perl, from winget |
| **Ghostscript**, to import PDFs | MacTeX's Ghostscript package (or Homebrew) | apt | the official installer from ghostscript.com |
| **Claude Code**, for Claude | Anthropic's installer | Anthropic's installer | Anthropic's installer |

The app itself needs no admin rights: it lives in `~/.local/share/latex-copilot` (Windows: `%LOCALAPPDATA%\latex-copilot`), with a `latex-copilot` command. Installing Python, the full TeX and Ghostscript asks for your password (macOS, Linux) or for permission (Windows).

### Connect your AI

The first time Latex-Copilot opens, its chat panel asks **Choose your AI**, unless the installer has already set one up:

- **Claude:** press **Use Claude**. If Claude Code isn't installed, Latex-Copilot installs it, then opens Claude's sign-in page in your browser. Sign in there, and the panel says **Connected**. There's no key to manage.
- **ChatGPT, Gemini and others:** pick one, press **Get a key** (it opens the service's page for that), copy the key, paste it in, and press **Connect**. Latex-Copilot finds the service's models and picks good ones. Change them under **Details** if you like.
- **On this computer:** install [Ollama](https://ollama.com/download) or [LM Studio](https://lmstudio.ai), download a model there, then pick it here and press **Connect**. No key is needed, and nothing leaves your computer.

Change or add AIs at any time with the chip next to the chat's title, or **Add another AI…** in the model menu. See [Use another LLM](#use-another-llm) for more.

### More about installing

- **From a copy** of this repository (a git clone or the zip): run `./install.sh` (macOS, Linux), or double-click `install.cmd` (Windows).
- **To update:** run the installer again. When a new version is out, Latex-Copilot shows **Update** in its toolbar.
- **Versions:** the commands above install the latest [release](https://github.com/Vitex-Lucens/LaTeX_Copilot/releases), which has passed the tests on Windows, macOS and Ubuntu. Each release's own installer installs exactly that version, and its `SHA256SUMS.txt` lists the files' checksums.
- **Without questions:** set `LATEX_COPILOT_YES=1` to take every suggestion, and `LATEX_COPILOT_AI=claude|other` and `LATEX_COPILOT_TEX=quick|full|none` to choose.
- **To remove the app:** `~/.local/share/latex-copilot/install.sh --uninstall` (macOS, Linux) or `%LOCALAPPDATA%\latex-copilot\app\install.cmd -Uninstall` (Windows). Python, TeX, Ghostscript and Claude Code stay installed.
- **Other Linux distributions:** the Quick TeX works everywhere. For the rest, install Python 3.10+, Ghostscript, and if you like the full TeX with `latexmk`, with your package manager.
- **To check your setup** at any time: `latex-copilot --check`.

## Use

**From the app icon:** click **Latex-Copilot**. It asks which folder to work in, in your system's own folder window, where you can also make a new folder for a new project. Then it opens in your browser. A new, empty folder offers to import a PDF or start a blank document. Picking a folder that's already open just shows it again. When you close its browser tab, Latex-Copilot stops by itself a couple of minutes later (never in the middle of a Claude edit or a PDF import). On macOS, the first time, the system may ask whether Latex-Copilot may use the folder you picked: allow it.

**From a terminal:**

```bash
cd path/to/your/latex/project
latex-copilot
```

Your browser opens Latex-Copilot at `http://127.0.0.1:8765`. Leave the terminal open while you work, and press **Ctrl+C** in it to stop.
The link it opens includes an access key, so other programs and other users on the computer can't use it. If you open the page some other way and it says so, use the link printed in the terminal (or start it again from the app icon).
Latex-Copilot finds the main document (the file with `\documentclass`) by itself. To pick a specific file, run `latex-copilot path/to/main.tex`.

| Area | What you can do |
|---|---|
| **Project files** (left) | Open files in tabs. Create files and folders, upload or drag in images, rename, delete. **★** makes a file the *main* document. Deleted files go to `~/.cache/latex-copilot/trash`, so you can get them back. |
| **Editor** | LaTeX highlighting, with separate undo per tab. **Ctrl+S** saves everything and recompiles. **Ctrl+F** finds text. **Ctrl+Enter** shows the cursor's line in the PDF. |
| **PDF** | **Select** tool: click any text to jump to its source line, in whichever file it lives. **Edit text** (or double-click with Select): change a paragraph's LaTeX in a box on the page; it saves and recompiles. **Edit page**: see below. **Pencil** and **Comment**: mark up the page for Claude. **Eraser** removes marks. Zoom with **−/+**. |
| **Claude** (right) | The chip next to "Claude" shows whether you're connected; click it to sign in or to see the account. Ask questions ("is the notation in chapter 2 consistent?") or ask for edits ("shorten the abstract", "split the results into its own file"). Your pencil marks and comments are sent with your next message. With **Include position** ticked, Claude also sees your current file, line and any selected text. Its steps fold into one line, so the answers stand out. Claude's edits are highlighted in green, the PDF recompiles, and **Undo AI edit** reverts the last one. **Stop** interrupts Claude; **New chat** starts a fresh conversation. Under the message box, pick the **model** (Opus writes best, Sonnet costs about half as much, Haiku is much cheaper and fine for small fixes) and the **effort** (low = quicker and cheaper). |
| **Layout** | Drag the thin bars between panes to resize them (double-click a bar to reset). The buttons at the far left and right hide the file tree and the chat. Choose Light, Dark or Auto theme; the **◐** button switches the PDF to a dark blue-green reading mode. |

### Edit on the page

**Edit page** (key **D**) turns the compiled PDF into the editor, a bit like a design program. The LaTeX changes to match, and the PDF recompiles a moment after you stop.

- **Type on the page:** click in a paragraph (or a heading, list item or table) and type. Select over its lines by dragging, double-click a word, triple-click or Ctrl+A for the whole paragraph, then type over it or delete it. Words in bold or other commands go, the commands stay (a `\textbf{…}` whose words are all replaced goes too); a list's numbers and a heading's number are LaTeX's, so they aren't typed in. Enter or a click elsewhere finishes; Esc drops what you haven't finished. A change that takes only part of something printed as one (some maths, or `\LaTeX`) isn't made; use **Edit text** for those.
- **Move things:** each paragraph, heading, list, list item, table and picture is its own block. Hover it to see what it is, and drag the handle on its left; the page makes room where it will go. Something its LaTeX puts at a fixed spot (a logo in the corner, say) is marked as placed, and isn't dragged.
- **Spacing:** point at the space between two blocks to see how big it is, and drag it up or down. That sets a `\vspace` there: the one already in your LaTeX if there is one (in its own unit), or a new one in points. Double-click the space to take out what was added.
- **Pin anywhere:** hold **Shift** (or Alt) as you drop, to pin the block at that spot on the page, for a logo for instance. Pinned blocks use the `textpos` package, added for you. Drag a pinned block to move it on the page. Figures float, so they can't be pinned; pin the picture itself.
- **Pictures:** drag a picture's corner to resize it. Drop a picture file on the page to add it there (with Shift, it's pinned).
- **Ctrl+Z** undoes the last change made on the page.

### Import a PDF (no LaTeX source needed)

```bash
latex-copilot path/to/report.pdf
```

This makes a project folder next to the PDF (`report-latex/`) and opens it. Press **Convert to LaTeX**. You can also run `latex-copilot` in an empty folder and choose or drop a PDF on the page.

Claude rebuilds the document as LaTeX that looks like the original and is easy to edit:

- **Text stays text.** It comes from the PDF's own text layer, so the wording is exact, and Claude turns it into real headings, paragraphs, lists, tables, maths, footnotes and links.
- **Figures become two layers.** Each figure is cut out as an image with its text removed (`figures/fig-02-1.png`), and its labels (axis titles, legends, callouts) are put back on top as real, editable text (`figures/fig-02-1.tex`).
- **Designed pages** (covers, posters, forms) can use a positioned copy instead (`layers/page-01.tex`): the page's graphics with each block of text placed exactly where it was.
- **Clean source.** A final pass goes over the whole LaTeX as an experienced author would: one block of text per paragraph (never a line per line of the PDF), named styles instead of repeated formatting, a tidy, commented preamble. The app makes sure it changes nothing in the document: the wording must stay exactly the same (otherwise the pass is undone), and every page is compared before and after.
- **Scanned pages** (no text layer) are read from the page images.

How it works: the app first takes the PDF apart on your computer. It measures the page layout, fonts, colours, columns, tables and figures, and writes them into `import/extraction.md`, next to an image of every page. Claude then follows a written conversion process ([`latex_copilot/prompts/pdf-import.md`](latex_copilot/prompts/pdf-import.md)) a few pages at a time. After each part the app compiles the result, and, if **Check the result against the original** is ticked, Claude compares each compiled page with the original and fixes differences. With **Clean up the LaTeX at the end** ticked, the final pass follows ([`latex_copilot/prompts/final-pass.md`](latex_copilot/prompts/final-pass.md)). When it's done, the **Original** button (or **O**) switches the PDF pane between your new document and the PDF you imported.

Conversion uses your Claude account like any other request: the model chosen under the chat box does the work. Opus is the most faithful; Sonnet costs about half as much and suits long documents. A 10-page document takes a few minutes. Generated files the final document doesn't use are moved to `import/unused/`, and the `import/` folder can be deleted once you're happy.

### Use another LLM

Pick **Add another AI…** in the model menu under the message box, or click the chip at the top of the chat.
Choose a service, press **Get a key** to open its page for that, paste the key, and press **Connect**. Latex-Copilot asks the service which models it has and picks good ones (newest first), which then appear in the model menu. To choose them yourself, open **Details**, press **Find models**, and list the ones you want.

- **Services:** OpenAI, Google Gemini, Anthropic's API, Mistral, DeepSeek, OpenRouter, and any other service that speaks the OpenAI protocol (`/v1/chat/completions`).
- **ChatGPT:** the key comes from OpenAI's developer site, which bills by use, separately from a ChatGPT subscription.
- **On your own computer:** Ollama and LM Studio need no key, and nothing leaves your machine. Keep them open while you work.
- **The model must support tools** (function calling), which is how it reads and edits your files. To import PDFs well it should also be able to see images. Small local models often struggle with long edits.
- **What it can do:** the same as Claude here. It reads and edits text files in the project folder, and nothing else. It can't run commands. Undo works the same way.
- **Your key** is kept in `~/.cache/latex-copilot/llm.json`, which only you can read, and is only sent to that service.
- Switching to another LLM starts a new conversation.

### Choose the LaTeX compiler

The menu next to **Recompile** sets the compiler for the project: pdfLaTeX, XeLaTeX, LuaLaTeX or [Tectonic](https://tectonic-typesetting.github.io). Those you haven't installed are greyed out.
**Auto** uses what the document asks for in its first lines (`% !TEX program = xelatex`), or else `--engine`.
LuaLaTeX and Tectonic ask you first, because they let a document change files outside its project. Tectonic downloads the packages a document needs, so it also works without a TeX installation.
When Tectonic is the only TeX on the computer (the installer's Quick choice), the PDF pane asks once: **Use Tectonic for all my projects**, or **Just this project**.

### Options

```
latex-copilot [PROJECT | MAIN.tex | FILE.pdf] [--engine pdf|xe|lua] [--model MODEL] [--port N] [--no-browser] [--latexmkrc] [--no-update-check] [--launch]
```

- `--engine xe` or `--engine lua` compiles with XeLaTeX or LuaLaTeX, unless you chose a compiler in the menu. The default is pdfLaTeX. A first line `% !TEX program = xelatex` in the main file does the same for that document. A document that asks for LuaLaTeX this way (`% !TEX program = lualatex`) needs your OK first, in the PDF pane, because LuaLaTeX documents can run Lua code that changes your files.
- `--model` picks the Claude model. By default it uses your Claude Code default.
- `--port` sets the port. If 8765 is busy, it uses the next free one automatically.
- `--latexmkrc` uses the project's `latexmkrc` file. It's off by default because a `latexmkrc` is a program that runs on every compile: only use it for projects you trust (for example ones that need `-shell-escape`).
- `--no-update-check` stops the daily check for a new version (so does setting `LATEX_COPILOT_NO_UPDATE_CHECK=1`).
- `--launch` starts it the way the app icon does: it asks for the folder in a window, and stops a couple of minutes after its browser tab is closed.

## Good to know

- **Claude edits files directly.** It can only read and edit files inside the project folder, and it can't run commands. Every edit is highlighted and can be undone with **Undo AI edit**. Using git in the project is still a good idea.
- **Usage:** Claude runs on your own Claude account, so it counts towards that account's usage. Each reply shows its model and cost. The header of the chat shows how big the conversation has become and what it has used so far. As a guide, an edit from PDF annotations costs about 2–3 cents on Sonnet, and a quick question on Haiku about a tenth of a cent.
- **Keeping usage low:**
  - Use **Haiku** or **low effort** for small fixes.
  - Press **New chat** when you move on to something unrelated: every message re-sends the whole conversation, and the meter turns orange when it gets long.
  - Your PDF annotations are sent compactly: the text they cover, the matching `.tex` lines, and a small cropped image only for pencil marks.
  - Claude starts with only the file tools this app needs. None of your other Claude Code plugins, connectors or skills are loaded.
- **Security:** the app runs on your computer and only accepts connections from your own browser, with its access key. Compiling never runs code from the project (no `latexmkrc`, no shell escape, no LuaLaTeX or Tectonic without your OK). If a document uses files from outside its project folder (that's how a document could copy private files into its PDF), the PDF is removed and the PDF pane lists them, until you allow them for that project. Claude can only read and edit files in the project. See [SECURITY.md](SECURITY.md).
- **Privacy:** only what you send to Claude, or to the LLM you picked, leaves your machine: your messages, the files it reads, and images of the pages you annotated. Importing a PDF sends Claude the extracted text and images of the pages. Once a day the app also asks GitHub for the latest version number (`--no-update-check` turns that off).
- **Problems?** Run `latex-copilot --check`. If the page shows "Lost connection", look at the terminal where Latex-Copilot is running, and at `~/.cache/latex-copilot/server.log`. To see exactly what was last sent to Claude, open `~/.cache/latex-copilot/last-prompt.md`.

## Use it in Native

There is also a version for [Native](https://app.withnative.ai), for teams that keep their work there. It's a separate app, in one file: [`native/latex-copilot.html`](native/latex-copilot.html). The installer above doesn't install it, and you don't need Native for the normal app.

**To install it** in your Native workspace, paste this to an agent that is connected to Native (Claude Code, for example):

> Install https://raw.githubusercontent.com/Vitex-Lucens/LaTeX_Copilot/main/native/latex-copilot.html as a Native app called LaTeX-Copilot (package `agent.latex-copilot`, contract `native.app.v2`, no needs or effects). Follow Native's app-builder guide. If it's already installed, update it.

Then open it from **Home** in Native and approve it. Each person approves it for themselves. Give it access to **Everything** if you want to use an LLM or make PDFs from it: Native doesn't let an app limited to some folders start an agent.

- **Where projects go:** choose the Native folder on the app's first page. On your computer, choose a usual folder for new projects. Each project then asks once: a new subfolder there, or a folder that already has its files. **Change folder** is always at the top of the Assistant panel.
- **Editing:** click text on the page preview and type, or press **Source** for the LaTeX. The preview is drawn by the app, close to the PDF but not the same: **Make PDF** compiles the real PDF on your computer and opens it.
- **LaTeX files** are in Native, so your team can edit them, and are copied to your folder when you press **Send**, **Make PDF** or **Sync folder**. Changes you make in the folder are copied back the same way.
- **PDFs and images** stay on your computer. The app never stores them in Native.
- **LLMs and PDFs** need Native Desktop, and TeX on your computer.

You can open the same project folder in the normal app, to see the real PDF beside the editor, draw on it or import one.

The page editing, chart previews and Assistant panel in the Native app are by the Native team (George Jones), from their [templates](https://github.com/withnative/templates/tree/templates/latex-copilot-0-1-2).

## For developers

You can run it straight from this folder with `python3 -m latex_copilot [project]`; it only uses the Python standard library.
`python tests/llm_test.py` tests other LLMs (with a stand-in service) and the choice of compiler.
`python tests/smoke_test.py` checks everything that depends on the system (compiling, SyncTeX, the PDF import, the server); GitHub Actions runs it on Windows, macOS and Ubuntu for every push (`.github/workflows/test.yml`).
The PDF analysis can be run on its own, which is handy when working on it: `python3 -m latex_copilot.pdf_import original.pdf text.json out-folder`, where `text.json` is what `static/pdf-extract.js` returns for the PDF.
To try the multi-part conversion on a short document, start the app with `LATEX_COPILOT_PART_PAGES=2` (or `LATEX_COPILOT_PART_WORDS`) set.
It also works as a normal Python package: `pipx install .`
The bundled JavaScript libraries are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
