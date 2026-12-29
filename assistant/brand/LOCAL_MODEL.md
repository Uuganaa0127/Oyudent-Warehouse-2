# Local product translation on Windows

## Start before signing in

Open Warehouse and wait for the sign-in screen's automatic hardware check. Choose **Start AI** if a supported model is installed. **Local AI settings** is also available in the sidebar. Warehouse checks the processor, RAM, disk space, NVIDIA graphics card, free video memory, CUDA runtime and installed vision models. It prefers the supported card with the most free memory. An explicit product translator GPU setting takes precedence for translation.

The invoice reader and product translator can share Qwen3-VL 4B or Gemma 4 E2B. Warehouse prefers an installed Qwen3-VL 4B Q4 with its vision adapter, then an installed Gemma 4 E2B Q4 with its adapter. Starting AI loads the model locally, validates a structured text response and asks the model to identify the color of a generated test image. Once the test succeeds, Warehouse enables the two features. The local server stops after the test and after each job, releasing video memory. Starting AI sends no invoices or account details to an outside service.

If files are missing, review the listed sources and size, then choose **Install and start AI** once. The check alone downloads nothing. On a compatible Windows x64 PC starting from scratch, allow 6 GiB of free disk space. If GPU memory is busy, close other GPU apps and start AI again. The packaged app already contains Node.js for product search.

- The portable llama.cpp runtime and CUDA libraries come from [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp/releases/tag/b13747) and use %USERPROFILE%\Oyudent-AI\Runtime\llama-b13747. The installer checks both archive digests before unpacking. It leaves the existing Unsloth installation and Windows driver settings alone.
- [Qwen3-VL 4B Instruct Q4_K_M and its Q8 vision adapter](https://huggingface.co/Qwen/Qwen3-VL-4B-Instruct-GGUF/tree/main) use %USERPROFILE%\Oyudent-AI\Models\Qwen3-VL-4B. The download checks both files against the expected SHA-256 digests.

Use an RTX 3060 or newer 60-class or higher NVIDIA card with at least 6 GB of video memory. Starting the vision model requires 5,200 MiB free. If CUDA is unavailable, check the NVIDIA driver and refresh the hardware check. Windows OCR and manual invoice entry remain available without a model.

## Product translation settings

The one-click setup enables **Product AI**. To change its settings separately, open **Add with AI**. The product translator has its own model, processor and on/off switch. An exact approved translation can be reused with AI off. PDF and invoice image recognition use separate settings.

**Automatic** looks for Qwen3 4B Instruct, Qwen3 8B, Qwen3-VL 4B and Gemma 4 E2B. It checks the neutral model folder at %USERPROFILE%\Oyudent-AI\Models, existing Warehouse model caches and the local Hugging Face cache. **Location** shows the file in use. **Choose GGUF** lets you select a trusted single-file model on a local drive. The app reads it in place and stores the path. Model selection copies and downloads nothing.

On supported RTX 3060 or better systems, GPU mode needs 5,200 MiB free for Qwen3 4B or 7,200 MiB for Qwen3 8B. If another program is using the GPU, select **CPU**. CPU translation may take a minute or more. Check both languages, names, amounts and warnings before approving a translation.

In the Windows app, choose **Install and enable AI** in **Add with AI** or **Receipts**. Warehouse downloads and verifies Qwen3-VL 4B, its vision projector and a private copy of llama.cpp. Setup selects NVIDIA CUDA or CPU and enables both product translation and invoice reading. No previous Warehouse application needs to run. Existing Unsloth installations remain available as a fallback when there is no managed runtime. Portable Qwen model filenames are Qwen3-4B-Instruct-2507-Q4_K_M.gguf and Qwen3-8B-Q4_K_M.gguf. Warehouse checks the original model digest before loading a detected portable model.

## Use an existing text model in place

In PowerShell, set the first variable to the absolute path of an existing trusted single-file GGUF model. The other two lines are optional. Choose a CUDA-enabled llama-server.exe with its runtime libraries and the GPU index reported by nvidia-smi. A full GPU UUID also works.

    $env:OYUDENT_BRAND_GGUF = 'D:\Models\Qwen3-4B-Instruct-2507-Q4_K_M.gguf'
    $env:OYUDENT_BRAND_LLAMA_SERVER = 'D:\llama.cpp\llama-server.exe'
    $env:OYUDENT_BRAND_GPU = '0'

Close Warehouse and start the current Windows executable from the same PowerShell window. The variables apply to processes launched from that window and leave saved Windows settings unchanged. OYUDENT_BRAND_GGUF overrides automatic selection for product translation only. The Qwen3 4B text model does not require an mmproj file. An invalid override produces an error.

## Check readiness

From the folder containing the assistant directory, run the following optional diagnostic.

    powershell.exe -NoProfile -File .\assistant\brand\translate.ps1 -CheckOnly

The check reports the detected card, free memory, model name and CUDA availability. It reads the GGUF header and lists the runtime devices without starting inference. If free memory is low, release GPU memory in other applications and refresh the hardware check in Warehouse.
