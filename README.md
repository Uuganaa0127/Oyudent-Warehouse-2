# Oyudent Warehouse 0.5.4

One Flutter application serves Oyudent and Centech. Login, inventory, product registration, Add with AI, receipts, transfers, stock counts, reference data and warehouse maps share the same screens.

## Install Warehouse on Windows

1. Download the **Setup-x64.exe** file from the [latest public release](https://github.com/Uuganaa0127/Oyudent-Warehouse-2/releases/latest) on a Windows 10 or 11 x64 PC. Save your work and close any old portable copy first.
2. Run Setup once for your Windows user. From then on, open **Oyudent Warehouse** from the desktop or Start menu. The old portable EXE will still start the older version.
3. Warehouse checks GitHub for a new stable version at startup, independently of login. To check manually, choose **Check for updates** at sign-in or the update icon next to the version in the sidebar. An offline check does not block work.
4. Choose **Update and restart** when you are ready. The app downloads the installer from this repository, checks the size and SHA-256, waits for draft writes, and launches setup. Finish any pending stock transactions first. **Later** leaves your version unchanged.

Setup installs under `%LOCALAPPDATA%\Programs\Oyudent Warehouse`. Windows **Settings → Apps → Installed apps** can remove the program. Updating or uninstalling keeps saved accounts and drafts, downloaded AI models and the AI runtime in their separate user folders.

## Changes in 0.5.2

- **All products** shows the Mongolian name when available and the lot numbers recorded at the selected branch. Search either name or a lot number. A variant without a recorded lot shows its catalog barcode.
- Select **Edit product** on a product row to update its name, Mongolian name, description, category or brand. Warehouse checks for concurrent edits and verifies the saved values on the existing product ID. The supplier determines the country. Existing variants and stock stay intact.
- New Warehouse transfers keep each stock ID, original receipt, lot number and expiry together. The receiving invoice is checked by variant, warehouse, lot, expiry and quantity. Multiple lots from the same supplier invoice stay separate.

**Deployment requirement** — Install the transfer-lot update in Admin Backend before dispatching new Warehouse orders in any app. An older server leaves the receiving batch blank. Warehouse keeps these orders pending when the server cannot confirm support. Do not dispatch those orders from POS or Admin until the server is updated.

## Dispatch a transfer from Warehouse or POS

Use one app for each dispatch. Both work with the same order. The sending branch needs **Зарлага гаргах** permission. A pending order has been saved. A processing order is being prepared. Both can still be waiting for stock to move.

1. In Warehouse, select the **sending branch**. Open **Transfers → Show pending** and select the existing order.
2. Choose **Review dispatch**. Confirm the invoice, destination, warehouses, lot numbers, expiry dates and quantities. Choose **Dispatch now** only when the goods are ready to leave. The updated server uses its current time and issues the selected source lots. Orders without a lot selection use FIFO.
3. Check **Receipt verified**. If the response was lost, choose **Check status** to reload the order without sending it again. If the receipt is missing, check POS stock movements and the receiving branch before doing anything else.

To dispatch in **POS 1.1.17** instead, select the sending branch online. Open **Зарлага → Бүх зарлага**, refresh, and locate the same invoice number. For a pending order, choose **Бэлтгэж эхлэх → Бэлтгэж байна төлөвт шилжүүлэх**. If it is already being prepared, skip that step. Choose **Зарлагын баримт үүсгэх**, pick the date and confirm **Хүргэлт бүртгэх**. The **баримт үүсгэхгүй** menu option changes only the status. It does not move stock. Refresh Warehouse to verify the receiving invoice.

## Changes in 0.5.0

- **Warehouses → Add shelf** lets you select the physical warehouse and reuse a section. Enter `1` or `C-1` for Centech section 1. In the same section, `C-1-1-1` is the bottom level of shelf 1 and `C-1-2-1` is the bottom level of shelf 2. The app suggests the next free shelf number. The warehouse map marks empty locations in gray, stocked locations in teal, items expiring within 30 days in orange and expired items in red.
- **Shelf scan** has its own sidebar entry. Use **QR labels** to print or save labels. Scan or select a shelf, scan each lot and enter the quantity. Check misplaced items before sending one count for approval. Unscanned items keep their recorded quantities.
- **Transfers** shows the sender, destination, status and days since the invoice date. Check a dispatched transfer against its linked receiving invoice to compare quantities by variant. Missing details leave the result unverified.
- **Receipts** can remember reviewed invoice columns and product matches for each supplier on this device. Review changes in unit cost or quantity and any selling price below cost. Enter selling prices manually.
- **Overview** links to records needing attention, including missing lots or expiry dates, negative stock, pending dispatches and count approvals that still need verification on this device. Users with review access to multiple branches can compare branches. The app remembers the silver or dark theme.
- **Stock forecast** estimates demand and suggests reorder quantities from 14, 30, 60 or 90 completed days of sales. It uses the earliest expiring lots first and assumes matched incoming stock arrives within the target period. Check delivery dates before ordering. Forecasting never submits an order or posts a receipt.

## Changes in 0.4.25

- Select the sidebar button beside search to make room for wide tables. Select a category or brand on Overview to open the matching inventory. The stock chart includes the units in smaller groups under **Other**.
- **Pending dispatch** means the sender saved the transfer. For Oyudent and Centech transfers, dispatch takes the goods out of the sender's stock and leaves them **In transit**. At the receiving branch, open the transfer and choose **Count and receive**. Only the counted units enter stock through the `TR-` receipt, and a shortage or different lot is recorded. Older servers create the full receipt at dispatch. Use the pending filter in Transfers to find outstanding orders.
- **Warehouses → Add shelf** suggests an available number. Review the warehouse, shelf and number of levels before saving. Printed codes such as `O-1-1-2` (Oyudent, section 1, shelf 1, second level) are separate from the IDs used to save locations.

## Lot numbers and count approval

- In **Review invoices**, red lines explain what blocked approval. Choose **Edit line** to correct the quantity, shelf, lot, expiry or price. **Keep original price** restores both recorded prices. **Keep receipt details** also restores the recorded lot and expiry. **Exclude line** leaves an overlapping stock ID out of a multi-product correction. **Undo** restores it.
- **Review correction** checks the revised report before any decision. The server stores immutable counts. **Reject and resubmit** rejects the original and sends one new report for a separate approval. The two writes are separate. If sending fails, reopen the original on the same PC and account to retry the saved correction. An uncertain submission retries the same timestamped data. Approved reports remain read-only and support syncing outstanding changes.
- Counts can correct dated, unnumbered imports when the complete original receipt, branch, and stock IDs are verified. The invoice number remains blank. A zero unit cost may default to the net price on the server.

- For a POS opening with zero units received, review the **existing** count under **Stock count → Review invoices**. Warehouse checks the original stock ID and quantity, applies the count once and saves the lot, expiry, price and shelf. The POS opening stays at zero units received. When its unit cost is zero, the server defaults it to the net price.
- Check the warning about overlapping pending counts before confirming. Approval affects every product in the selected report. If a second count covers the same stock, compare the proposed values and check the other lines before deciding.

- In **Add product**, select **Auto** or leave **Lot number** blank. Warehouse checks the number against the shared product catalog before saving. A QR label encodes that same number. If you enter a duplicate manually, the form asks you to choose another.
- In **Stock count**, **Refresh** reloads branch balances. Check the lot number, expiry and shelf, then send the session for approval. A short confirmation includes the report number. If the app reports an unverified submission, check **Count history** before sending anything again.
- Approve in Warehouse to apply receipt changes and move counted units to their new shelves. A move needs permission to edit locations. A receipt change needs permission to edit incoming invoices.
- After approval on the Admin website or an interrupted update, open **Count history → Review counts**, select the approved report, then choose **Check and sync changes**. Refresh an open report to see a decision made on another PC. The sync checks what was already saved and skips those writes.

## Windows AI setup

1. Open the Windows x64 EXE. Let it check the PC. The hardware check and sign-in do not download models.
2. Choose **Start AI** to verify an installed model. Warehouse prefers a complete Qwen3-VL 4B installation and can use an existing Gemma 4 E2B installation. Login, invoice reading and product translation share the same setup.
3. If files are missing on a supported RTX PC, review the size on **Install and start AI**. A fresh setup downloads one Qwen3-VL 4B model, its image adapter and the required llama.cpp and CUDA runtime files. Allow 6 GB of disk space and 5,200 MiB of free video memory. On a PC without a supported GPU, optional CPU setup is available in Receipts and Add with AI.
4. Wait for the local tests to finish. Check the recognized lines and translations before saving. A compatible setup can be rechecked without downloading the files again.

## Changes in 0.4.21

- Open **Receipts** and select **Negative stock** to review internal POS lots whose invoice numbers start with `NEG-STOCK-`. These read-only records show their current balance, including zero. Regular receipts and the dashboard exclude these lots. You can also filter for them in Activity.

## Changes in 0.4.20

- Open the Windows app and let the sign-in screen check this PC. **Install and start AI** downloads only missing components. **Start AI** uses an installed model. A local text and image test runs before enabling invoice recognition and product translation.
- The packaged executable includes the installer and Node.js for product search. Setup checks the signed-in Windows user's local files and needs no separate Python, Unsloth or Ollama installation. Product web search requires internet access.
- **Remember reviewed matches** reuses verified invoice selections even without a GPU training environment. Suggestions always require review.

## Changes in 0.4.19

- Overview uses the selected branch's loaded data. Choose a total to see inventory or pending incoming invoices. Low stock counts shelf balances at or below their minimum. Near expiry includes expired stock and positive balances expiring within 30 days. Choose **Zero** or **Expired** to narrow the list.
- When a branch returns no minimums, click **Alert at ≤ 0** in Low stock to choose a limit for the current session. It applies only to that branch's dashboard, inventory filters and alerts. Product records remain unchanged. Units on hand counts positive balances. Warehouse flags incomplete totals if it excludes fractional or missing quantities.
- Switch the stock chart between category and brand. Select a named bar to filter Inventory. Percentages are shares of all units on hand, including groups below the top four. The period menu changes both the daily chart and its totals. Connected mode counts documents. Demo mode counts units received and issued.
- Add an incoming invoice, resume a count or open an authorized count review from Overview. **Refresh overview** reloads the branch. The timestamp shows the latest successful stock read.
- A refresh reuses its verified branch list and product index. Independent reads can run together, with up to four detail requests at once. Count approval rechecks the report and affected receipts before saving. Receipt changes are still written and verified individually.

## Changes in 0.4.18

- In **Stock count**, use **Add to count** for each lot. Updating a saved shelf replaces its line. **Finish count** opens one invoice with the entire branch session, including filtered products and other pages. **Continue counting** returns to the draft.
- Select **Send for approval** once. Warehouse sends one count report and shows its number. Signed-in staff can then begin the next session. If Warehouse cannot verify the submitted lines, check **Count history** before trying again.
- Reviewers can open **Review invoices** to approve or reject a whole session. The totals include every page. Lot, shelf, expiry and selling price changes are shown with the quantities. A stock count has its own report number and does not create an incoming delivery.

## Changes in 0.4.17

- On Windows, choose **Start AI** before signing in to check your hardware and test a compatible local model. If files are missing, you can approve a verified download of the portable llama.cpp runtime with CUDA, the Qwen3-VL 4B model, or both.
- New receipts and saved invoice edits no longer have purchase cost fields. Enter selling prices manually, even when invoice pricing is on.
- In **New incoming invoice**, turn on **AI invoice pricing** to calculate unit costs from invoice prices. Enter an exchange rate for foreign invoices. Warehouse splits freight, customs and two other charges in MNT across lines by value.

## Changes in 0.4.16

- Each received lot number is its barcode in Warehouse. Leave **Lot number** blank on a new receipt to generate a code. For existing stock with an empty lot, Stock count previews the code and saves it to the original receipt only after approval. Shelves of the same stock share a code. If a server supplies neither the lot field nor a receipt link, verify the receipt before assigning a code.
- Stock labels use the saved lot by default. When several lots exist, select one to print. The shared variant code stays available for older labels.
- Stock count price corrections affect selling prices only.

## Changes in 0.4.15

- Stock count (Тооллого) can now correct the lot number, expiry and selling price on a received lot. Use the same values on every shelf of that stock. Submit the count and check that the proposed changes appear in **Count history → Review counts** before approving. Older reports with plain text notes require a manual receipt edit.
- After approval in Warehouse, the app saves the corrections to the original receipt and checks the saved values. The reviewer needs permission to edit receipts. The product barcode, purchase cost and original quantity received stay unchanged. Rejection leaves the receipt untouched.
- Approval and receipt editing are separate requests. If a receipt has changed since the count, check it before making further edits.
- The silver background and section borders separate the panels. Product search supports **Lot number**.

## Changes in 0.4.14

- In Stock count, choose a variant's **Choose lot** button to see the received lots for your branch. Filter by lot, shelf, expiry or price. A barcode shared by several lots opens the chooser. Each shelf keeps its own unfinished count when you switch.
- Select **Count** to check the printed lot, pick an expiry date and enter the selling price with or without VAT. The paired amount uses the app's 10% VAT rate. Enter the quantity and choose **Save to draft**. A count report keeps the original stock ID. The report sends the observed expiry and records lot and net price differences in the shelf note for review. Approval updates quantity and shelf.
- To change receipt details, use **Edit receipt** on the existing lot. The app verifies the stock ID and source receipt, puts the selected line first and requires a separate save. Recount affected drafts after a receipt correction. For unreceived stock, select **Receive new lot** to open a receipt for that variant.

## Changes in 0.4.13

- Stock count (Тооллого) includes the product catalogue, including variants without a balance. Each received lot shows its lot number, expiry and sale price excluding VAT. A dash means a value is missing. A recorded zero price remains zero. A signed-in count requires a received stock record before a quantity can be submitted.
- Open the scan icon to read a QR code or barcode. On Windows the camera opens inside Warehouse and decodes frames locally. Center one label in the preview. Select **QR only** to ignore nearby linear barcodes. Shelf scans start in this mode. Use the switch button to change webcams. For a USB or Bluetooth reader, select keyboard mode with an Enter or Tab suffix. You can also paste a code and press Enter. A 2D reader or camera is required for QR labels. The web app requires HTTPS or localhost for camera access.
- Search runs across the loaded results before paging. If the server omitted a product's variants, find the product by name and select Load variants before searching by its barcode. In a transfer, scanning a unique available lot adds it to the draft. Multiple matches require a selection.
- Large lists start at 25 rows. Choose 10, 25, 50 or 100, use the arrows, or select the page number to jump. Counts, invoices and transfers retain draft edits when changing pages.
- Use the calendar or enter YYYY-MM-DD for invoice, transfer and expiry dates. The selected receipt date is stored in the draft and submitted with the invoice.

## Changes in 0.4.12

- Signed-in Activity shows receipt invoices, transfer orders and recent shelf history for the selected branch. Open a document to see its lines. Open a shelf record to see the movement, lot or count. Search by invoice number, product, barcode, REF, lot or shelf. Search uses the details loaded so far.
- The server limits recent shelf history. A warning appears when a source is missing. Use Stock count → Count history for complete count reports and approvals. A shelf move can remain visible even after the lot sells out.
- The signed-in chart counts dated receipt invoices and transfer orders separately. A transfer can also have a receiving invoice. The chart counts documents, so do not add the two series to calculate stock. Use Inventory for balances. Demo mode keeps its local quantity chart.

## Changes in 0.4.11

- The branch selector uses blue for Oyudent and teal for Centech. The dashboard and shelf map use a lighter blue background. Selected shelves remain amber.
- In Warehouses, check the labels below the search box to see where shelf codes and the 3D map are stored. On servers without shared layout editing, refreshing the shelf list keeps your saved local map.
- If the branch shelf list fails to load, use Reload shelves before editing. Submitting a custom code immediately after typing now uses the latest value.

## Changes in 0.4.10

- In Register product, enter the name and select the brand and category. Use Auto beside REF or barcode to fill the current variant. In a connected branch the server generates the barcode. The form no longer asks for a product code.
- Open a label and choose Code 128 or QR code. Select the variant code or the lot when available, then preview and print.
- Receipt summaries show the invoice number and date. Brand search and filtering still work. If the server accepted a receipt but the history has not caught up, refresh Receipts before posting again. An incomplete list can temporarily include previously loaded records for the same branch and session.
- In Stock count, open a lot and select its new shelf before submitting for approval. Review the old and new locations. Approval applies the new placement.
- In Transfers, open a demo transfer or a returned POS order in the sending branch. Select Edit transfer to correct the invoice number, date, quantities and prices. Review both branches and the total before confirming.

## Run in VS Code

Open the folder containing this README and pubspec.yaml. For Windows, run the following in the integrated PowerShell terminal with Flutter and the native Visual Studio C++ desktop tools installed.

```powershell
flutter pub get
flutter run -d windows
```

In VS Code, **Terminal → Run Task → Warehouse: Run Windows build** runs the source checkout with Flutter on your PATH. The Flutter Windows debug configuration uses your source and needs the Flutter extension. The Edge configuration runs a web preview at [127.0.0.1:8799](http://127.0.0.1:8799/). Direct web access depends on the API allowing the browser origin. The Windows application supports the local AI tools.

## Publish a Windows update

A push to `main` builds and tests the portable EXE and Windows installer. [Windows EXE in GitHub Actions](https://github.com/Uuganaa0127/Oyudent-Warehouse-2/actions/workflows/windows.yml) holds the test builds. Clients only see published releases.

1. Increment the version and build number in `pubspec.yaml`. Keep `demoVersion` in `lib/main.dart` and the title in `windows/runner/main.cpp` in sync. Use a new X.Y.Z for each release.
2. Push the commit to `main` and confirm the Windows build passed. Tag that exact commit when ready to publish. For example, for a future 0.5.4 release with the tested commit checked out, run `git tag v0.5.4` and `git push origin refs/tags/v0.5.4`.
3. Check **Publish Warehouse for Windows**. The tag must match the app version. The job verifies the installer from the successful main build, checks the uploaded draft and publishes it as the latest release. Never move an existing release tag. If an upload fails, inspect the draft before retrying.

## Build the Windows EXE locally

Use Inno Setup 6.3 or newer, PowerShell 7.2 or newer, Flutter 3.50.3, the Visual Studio C++ desktop tools with the x64 redistributable, and the official Node.js 24.24.0 x64 runtime on PATH. From the project root run

```powershell
flutter pub get --enforce-lockfile
flutter build windows --release --no-pub
$exe = ./tools/package-windows.ps1
./tools/verify-windows.ps1 -Path $exe.FullName -CheckWindow
```

The packager writes the per-user Setup EXE and a portable EXE under `build/artifacts`. It checks the embedded files before copying the EXE there. The optional window test launches it twice in a temporary profile and checks that both windows respond. It requires an interactive Windows session.

## Sign in and verify the branch

Sign in with your Oyudent account. The app uses the Warehouse 1.7.3 login and account endpoints, keeps your session in memory and reads the authorized branches, stock, catalog, reference data and invoices. Select a branch using the top-right picker. If several sites have the same name, the picker displays their server IDs. Switching clears the prior balances and loads the selected site. Drafts are kept separately by account and branch. A warning identifies missing catalog or stock data when only part of the download succeeds. A failed load shows a retry action. Sign out from the sidebar.

**Signed-in submissions can change production data.** Use Continue with demo to practice with sample records. **Product assistant** on the sign-in page opens the local workspace. Open Add with AI from the signed-in sidebar to work with your branch's catalog. Reviewing an AI suggestion or saving an incoming invoice does not submit stock.

## Find a product by brand

1. Choose a brand from the searchable field at the top right of a new receipt or incoming invoice. On a phone this field appears first. Choose a product and then a variant. Product search includes REF and barcode. A scanner can also identify the brand automatically on a blank receipt.
2. If a match is missing, use Add product or Add variant directly in the search list. Registration keeps your brand, invoice number and earlier lines. Saving returns to the original line. A single new variant is selected automatically. If you created several, choose one from the Variant dropdown.
3. Changing a brand asks for confirmation before removing incompatible selections. Scanning another brand leaves the line unchanged. Imported invoices use your selected brand first. If a file includes several recognized brands and no brand is selected or explicitly declared, it can be reviewed as a mixed delivery.
4. Use the Brand filters in Inventory, All products, Receipts, Incoming invoices, Transfers and Stock count. Stock transfers work with available lots. Use the missing-product request during a count if the item is absent.
5. Enter selling prices in whole Mongolian tögrög (MNT). For foreign invoices, turn on **AI invoice pricing**, check the three-letter invoice currency and enter the MNT value of one unit of that currency. MNT invoices need no exchange rate. Online amounts unavailable in MNT are shown with a dash.

## Finding missing catalog data

While signed in, open Reference data and select a group. The table fetches the branch directory directly, keeping its original names, codes, dates and additional fields. Entries sharing a name remain separate. Product registration needs a supplier code from the authorized partner list. Search by code or by English or Mongolian name. Category search also matches a parent category.

All products includes products with zero stock. Opening a product or selecting it on a receipt requests its variants when the summary list has none. If loading fails, use Retry before trying to add a missing variant. A product with no balance can be registered without receiving stock. Use the scan icon on a receipt line to identify a variant by barcode, REF or lot.

## Daily work

- Overview shows low balances, lots expiring within 30 days or already expired, incoming products and recent invoices. Select a row to open its source record. Inventory omits product totals and the stock value column.
- In All products or Inventory, open a product and choose Edit variant. Stock, shelf links and prior invoice details are preserved. The printed label action uses the current variant data.
- Select Product requests beside Add product to review a missing item and its photos. Register the product from that request. Saving resolves the request. Add product opens regular registration independently.
- Unfinished registrations, receipts, transfer carts, counts and map edits stay on this device. Close the form with X or Back and reopen the same workflow in the same branch to continue. Use Discard draft to start over. In the layout editor Cancel explicitly discards changes. Saving or posting clears the relevant draft. Wait for local saving to finish before shutting down the PC.
- Stock count saves draft rows locally. Signed-in staff can request approval for existing stock. Count all shelves for a split lot. The server handles decisions and report history according to the account’s permissions. Receive a new lot before counting it online. Demo counts simulate submission and approval locally.
- The current UI supports whole quantities. It warns if it cannot load a stock row or if the row contains fractional units. Check the server before acting on incomplete results.
- Product requests and incoming invoices are shared with the other devices of the branch when the server supports it. They are saved on this device first and sent when the server is reachable. Incoming invoices shows Not sent yet, a duplicate number, or a change made on another device. If two devices edit the same invoice, the first save is kept and the other edit stays as an unfinished draft. On an older server both stay on this device.

## Review and correct a receipt

Open **Receipts** and select an invoice. The detail window loads its product lines by receipt and branch. Search within a multi-line invoice by product, variant, REF or lot. Use Retry when loading fails. The list search includes lines loaded for that branch.

Choose **Edit invoice** to correct its number, date, quantities, lots and expiry dates. The editor preserves the saved unit costs. For online receipts, check sale prices with and without VAT. Fill any missing sale prices before saving. Product, variant, warehouse and stock identifiers stay attached to each original line. Linked transfers and records missing the required identifiers or original quantities are read-only.

Closing the editor keeps unfinished changes on this device. Discard edits clears them. Confirming a signed-in edit can change the live stock. The app checks the original lines again before submitting and sends one update with the existing invoice ID. If an update is unconfirmed, refresh the invoice and balances before retrying.

## Receipts, transfers and storage

- Select New incoming invoice. Enter a number, choose a brand from the searchable list, select products and variants and enter expected quantities. You can also import invoice text or a file. Save incoming keeps the record in the selected branch. The overview shows the expected products. You can also choose Save as incoming from a new receipt.
- Turn on **AI invoice pricing** to review or enter each **Invoice unit price**. Imported source text stays visible for comparison. Enter **Freight**, **Customs**, **Other charge 1** and **Other charge 2** as whole MNT amounts. Leave unused charges blank. Each line receives a share of the charges in proportion to its invoice value (quantity × unit price). Review **Per unit with charges** before receiving stock. The calculation works without a local model.
- With pricing off, manually entered lines reuse the variant's previous unit cost in the branch. A new manual line with no cost history uses zero.
- Open Edit & receive on arrival. Check actual quantities, lot, shelf and expiry. Enter selling prices manually in MNT. The VAT calculation uses 10%. Use Save changes to keep waiting, or Confirm receipt to update inventory once and move the invoice to Receipts. Closing the editor keeps unfinished changes on this device. Cancelling a pending invoice leaves stock unchanged.
- The receiving form maps each lot to its registered warehouse and shelf IDs. In the event of an unconfirmed save, refresh the server records and check for duplicates before submitting again.
- Transfers lists orders between Oyudent and Centech. If a response is lost, refresh and check Admin for the existing order before retrying. Delivered transfers and linked receiving invoices remain read-only.
- Add warehouse and Add shelf send the new names and addresses to the server. Delete shelf removes an empty address on servers with a shared map. The server refuses if the shelf holds stock or is in a pending count.
- In Warehouses add a warehouse with an optional address, select it and add shelves. Rotate, zoom or tap a shelf. Search for any product, shelf or lot, then select a result to locate it. All products lists the local catalog including zero balances. Inventory shows branch lots and shelves.
- In Warehouses open Edit layout. Add a shelf, move it by dragging or swap two positions. Set floor and shelf dimensions in centimetres, choose the level count, and use Add wall, Remove wall, Clear walls or Undo. The 3D preview updates with the floor plan. Save layout to apply the changes.
- A numbered shelf has 1 to 8 levels, starting at the bottom. Each level has its own address in receiving and counting. The map groups them vertically. Existing custom labels and three-part column codes stay valid.
- When a warehouse supplies an integer `layout_version`, Save layout sends the 3D drawing, walls and rack positions to the branch server. Otherwise the saved drawing stays on this device for that account, branch and warehouse. Moving a rack on the map changes the drawing only. To move stock, open a lot in Inventory and use Move stock.
- Reference data uses the server’s supported groups. Weight comes from the variants.

## Product search and translation

On Windows, open **Add with AI → Find products**. Search by name, REF or manufacturer, or paste a public product or catalog link. A brand is optional. Use Run agent for a list of products or links. Select pictures and review descriptions in Drafts. You can add photos manually or export a ZIP containing product details and pictures. Some websites block automatic reading.

Web search uses Node.js 22 or later and an internet connection. If the runtime is missing, Set up web search downloads Node.js 24 from nodejs.org into the local user profile and verifies it before use. It does not require an administrator token. Searches send the brand and query to the search service. Reading product pages requests the selected page and its public images.

In **Add with AI**, use the same model selected at setup for product translation. If you need a different installed model, choose it in the translation controls. Review the source, English description, Mongolian name, translation, amounts and warnings. Choose Approve translation to teach the app your correction. Exact matches work offline without a GPU. Similar approved examples help the local model translate other products from that brand. This reuses examples without modifying model weights. On Windows, Export training data creates approved JSONL and separate Unsloth train and evaluation files under Documents/Oyudent/Training. The evaluation file stays empty until there are at least five distinct product groups.

Review registration opens the standard product form with the selected photos, REF, size, weight and descriptions. Save product adds it to the shared catalogue. Translation approval and stock receipt are separate actions.

The search, photo extraction and translation modules from the Warehouse AI project run as local workers inside the Windows workflow. The Windows executable contains Node.js 24. For development, install Node.js on your PATH or use the in-app runtime setup. Open Learning to review corrections, update terminology, or import and export reviewed language data as JSON. Review a preview before applying an import. Import approved products reads an earlier Product-data folder containing Approved.json. See [local text model setup](assistant/brand/LOCAL_MODEL.md) for optional Qwen settings.

## Invoice recognition on Windows

Open **Receipts → New receipt** to read a photo or PDF and compare the invoice with the active catalog. No brand is required for import. Registered variants, possible missing variants, new products and ambiguous matches appear separately. Select the correct existing product before adding a variant. Review the prefilled details and save each missing item. Registering does not receive stock. Check every line before confirming receipt.

Local AI is off by default. At launch, Warehouse checks the CPU, RAM, GPU, video memory, free disk space and installed models locally. Sign-in remains available during the check. Select **Start AI** if a supported model is installed. A successful structured text and image test enables both the invoice reader and Product AI. Warehouse loads the model on demand and releases it after each job. Open **Local AI settings** in the sidebar to recheck or turn off AI. Settings chosen before login apply to the next profile. Existing accounts retain separate preferences unless you explicitly change them.

When needed, GPU setup uses pinned llama.cpp b13747 Windows x64 binaries from GitHub. The optional CPU installer uses b13677. A new model install uses Qwen3-VL 4B Instruct Q4_K_M with the Q8 vision projector from Qwen on Hugging Face. It checks the SHA-256 digests before use. The runtime stays under %LOCALAPPDATA%/Oyudent/Warehouse/ai and the model under %USERPROFILE%/Oyudent-AI/Models/Qwen3-VL-4B. Setup does not change the system PATH. OCR and manual entry remain available.

If the model is off or unavailable, Windows OCR can still read text. The review compares independently readable invoice lines with AI output. Check flagged rows against the original document and correct them before confirming. Other formats may need manual edits. Phones, tablets and browsers without the Windows runtime use manual entry or pasted text. Device data stays local.

For structured input, use a header line beginning with Invoice, an optional Brand line and one row per product in this order.

```text
Invoice: INV-4058
Brand: VITA
YZ-ST-A2-18 | VITA YZ ST Multicolor | 6 | A971 | 2028-05-11 | 485000 MNT
VM9-A2-12 | Ceramic powder | 8 | A974 | 2028-08-20 | 28000 MNT
```

The portable EXE includes the assistant scripts, Node.js and the Visual C++ runtime. It extracts to a versioned directory under `%LOCALAPPDATA%\Oyudent\WarehouseFlutter` on first launch. The reader uses Windows PowerShell and WinRT OCR. Optional translation and invoice models stay on the device.

## Local invoice learning on Windows

Turn on **Local AI**, then **Invoice matching** to opt in. A built-in CPU matcher works without Python. A compatible existing CUDA PyTorch installation can accelerate it. OY_TRAIN_PYTHON can point to a compatible Python executable.

Review extracted lines and choose **Save reviewed matches** or post a reviewed receipt while learning is enabled. Warehouse keeps up to 256 distinct structured supplier product names and codes with the selected variant ID. Later confirmations replace earlier mappings. Lines awaiting review or with ambiguous codes are excluded.

The local matcher learns a small kernel classifier from text features. Qwen and Gemma remain unchanged. For an unrecognized line, the app offers a learned suggestion when scores are sufficiently distinct. Select the suggestion to use it. The model never posts stock. History shows saved matches, Train now retrains and Swap with previous model reverses a training update. When enough examples exist, the display compares the trained matcher and nearest text similarity on held-out examples. Small samples cannot establish real-world accuracy. Turning learning off stops training and suggestions and keeps the local history. Reset demo removes local training data along with both branches.


## Data and tests

Demo data stays in %APPDATA%/Oyudent/WarehouseDemo/v47.json, with read support for older snapshots. Signed-in drafts, approved language data and local maps use separate account files under the accounts-v47 subfolder. Signing out removes the active session and detaches server balances from the screens. A browser stores its local notes in IndexedDB.

The new dashboard uses [the API client](API-COVERAGE.md) and Flutter data adapters. No old warehouse dashboard, AI web editor, separate localhost server or old project checkout is required.

```powershell
flutter test
dart analyze lib test
node --test test/brand_reader_test.mjs
```

API tests use mock responses. The optional hardware and filesystem tests require a separate opt-in. No live account or stock update is needed to run the test suite.
