# Nexasis AI Agent backlog

## v0.9.1 performance investigation

- [ ] Reproduce the reported seven-minute Gemma 3 4B response on the 8 GB iQOO 15R. Measure first-token latency, tokens per second, memory and thermal status. Distinguish slow generation from a stall and preserve partial answers on cancellation.

## Next task — Knowledge Studio and specialized offline agents

- [ ] Let users create profiles for Android support, personal assistance, business or development. Keep custom instructions, approved personal memory and reference material separate.
- [ ] Import PDFs, text, saved web content, Q&A and business datasets. Allow source review, updates and deletion.
- [ ] Index passages locally in SQLite. Retrieve relevant passages for the selected profile, cite sources and flag insufficient evidence. Updating knowledge should work without retraining.
- [ ] Keep direct Android tools for common commands. Treat imported material as data. Require explicit approval for every device action and distinguish live measurements from document claims.
- [ ] Benchmark Qwen2.5 1.5B Instruct Q4 and other lightweight GGUF models against the performance baseline. Evaluate optional fine-tuning separately using only authorized data.

### Acceptance checks

In airplane mode, answer a question from a local document with a verifiable citation. Switch profiles and confirm isolation. Edit and delete the source and verify that stale passages disappear. Confirm that embedded instructions cannot trigger device actions.
