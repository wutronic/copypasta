# Third-party components

CopyPasta's own code is MIT licensed (see LICENSE). It uses the following, each under its own license.

| Component | Used how | License |
| --- | --- | --- |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) v2.0.3 | `Sources/CSherpa/c-api.h` is copied unmodified from the project. The runtime libraries are downloaded by `scripts/fetch-deps.sh`, not stored in this repo. | Apache-2.0 |
| [ONNX Runtime](https://github.com/microsoft/onnxruntime) | Shipped inside the sherpa-onnx runtime download. | MIT |
| [NVIDIA Canary 180M Flash](https://huggingface.co/nvidia/canary-180m-flash) (ONNX int8 export by the sherpa-onnx project) | Speech model, downloaded by the app on request (`Sources/CopyPasta/ModelDownload.swift`), not stored in this repo. | CC-BY-4.0 |
