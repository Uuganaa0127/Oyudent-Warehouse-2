# Local product translation on Windows

Open **Add with AI** and turn on **Product AI**. The product translator has its own model, processor and on/off switch. An exact approved translation can be reused with AI off. PDF and invoice image recognition use separate settings.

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
