import os
import tempfile
import unittest
from unittest.mock import patch

import ai_service
from benchmark_study_companion import (
    CHAPTER_SPECS,
    BenchmarkEmbeddingService,
    OfflineGeminiProxy,
    build_chapter_pdf,
    build_single_chunk_pdf,
    evaluate_fixture,
    run_study_companion_benchmark,
)
from rag.retrieval_service import RagService
from rag.vector_store import ChromaVectorStore


class StudyCompanionBenchmarkTests(unittest.TestCase):
    def test_production_default_remains_8(self) -> None:
        self.assertEqual(ai_service.MAX_COMPANION_CHUNKS, 8)
        self.assertEqual(ai_service.MAX_PDF_CONTEXT_CHARS, 60000)

    def test_single_chunk_real_pdf_control_parity(self) -> None:
        corpus = build_single_chunk_pdf()
        res_8 = evaluate_fixture(corpus, max_companion_chunks=8)
        res_4 = evaluate_fixture(corpus, max_companion_chunks=4)

        for res in (res_8, res_4):
            sc = res["study_companion_metrics"]
            self.assertEqual(sc["total_chunks"], 1)
            self.assertEqual(sc["chunks_processed"], 1)
            self.assertEqual(sc["digest_calls"], 0)
            self.assertEqual(sc["synthesis_calls"], 1)
            self.assertEqual(sc["generation_calls_total"], 1)
            self.assertFalse(sc["truncation_expected"])
            self.assertEqual(sc["chapter_coverage_proxy_pct"], 100.0)

        self.assertEqual(
            res_8["study_companion_metrics"]["prompt_chars_sent"],
            res_4["study_companion_metrics"]["prompt_chars_sent"],
        )

    def test_three_chunk_pdf_equivalence(self) -> None:
        corpus = build_chapter_pdf(3)
        res_8 = evaluate_fixture(corpus, max_companion_chunks=8)
        res_4 = evaluate_fixture(corpus, max_companion_chunks=4)

        for res in (res_8, res_4):
            sc = res["study_companion_metrics"]
            self.assertEqual(sc["total_chunks"], 3)
            self.assertEqual(sc["chunks_processed"], 3)
            self.assertEqual(sc["digest_calls"], 3)
            self.assertEqual(sc["synthesis_calls"], 1)
            self.assertEqual(sc["generation_calls_total"], 4)
            self.assertFalse(sc["truncation_expected"])
            self.assertEqual(sc["chapter_coverage_proxy_count"], 3)
            self.assertEqual(sc["chapter_coverage_proxy_pct"], 100.0)
            self.assertEqual(res["rag_grounding_metrics"]["citation_accuracy_pct"], 100.0)

        self.assertEqual(
            res_8["study_companion_metrics"]["prompt_chars_sent"],
            res_4["study_companion_metrics"]["prompt_chars_sent"],
        )

    def test_eight_chunk_pdf_full_coverage_vs_four_chunk_truncation_and_notice(self) -> None:
        corpus = build_chapter_pdf(8)
        from pdf_service import extract_pdf_text

        pdf_text = extract_pdf_text(corpus.pdf_bytes)

        # Verify explicit truncation notice in synthesis prompt for B (4 chunks) and absence for A (8 chunks)
        captured_prompts_8: list[str] = []
        proxy_8 = OfflineGeminiProxy()

        def spy_8(*args, **kwargs):
            captured_prompts_8.append(args[0] if args else kwargs["prompt"])
            return proxy_8(*args, **kwargs)

        with (
            patch.object(ai_service, "MAX_COMPANION_CHUNKS", 8),
            patch.object(ai_service, "_call_gemini", side_effect=spy_8),
        ):
            out_8 = ai_service.generate_study_companion(pdf_text, "eight.pdf")

        captured_prompts_4: list[str] = []
        proxy_4 = OfflineGeminiProxy()

        def spy_4(*args, **kwargs):
            captured_prompts_4.append(args[0] if args else kwargs["prompt"])
            return proxy_4(*args, **kwargs)

        with (
            patch.object(ai_service, "MAX_COMPANION_CHUNKS", 4),
            patch.object(ai_service, "_call_gemini", side_effect=spy_4),
        ):
            out_4 = ai_service.generate_study_companion(pdf_text, "eight.pdf")

        self.assertEqual(out_8.total_chunks, 8)
        self.assertEqual(out_8.chunks_processed, 8)
        self.assertNotIn("[Note: Synthesized first", captured_prompts_8[-1])

        self.assertEqual(out_4.total_chunks, 8)
        self.assertEqual(out_4.chunks_processed, 4)
        self.assertIn("[Note: Synthesized first 4 of 8 document parts.]", captured_prompts_4[-1])

        res_8 = evaluate_fixture(corpus, max_companion_chunks=8)
        res_4 = evaluate_fixture(corpus, max_companion_chunks=4)
        sc8 = res_8["study_companion_metrics"]
        sc4 = res_4["study_companion_metrics"]

        self.assertEqual(sc8["generation_calls_total"], 9)
        self.assertEqual(sc4["generation_calls_total"], 5)
        self.assertEqual(sc8["chapter_coverage_proxy_count"], 8)
        self.assertEqual(sc4["chapter_coverage_proxy_count"], 4)
        self.assertEqual(sc8["chapter_coverage_proxy_pct"], 100.0)
        self.assertEqual(sc4["chapter_coverage_proxy_pct"], 50.0)
        self.assertGreater(sc8["prompt_chars_sent"], sc4["prompt_chars_sent"])

    def test_ten_chunk_pdf_ceiling_and_truncation_notice(self) -> None:
        corpus = build_chapter_pdf(10)
        from pdf_service import extract_pdf_text

        pdf_text = extract_pdf_text(corpus.pdf_bytes)
        captured_8: list[str] = []
        proxy_8 = OfflineGeminiProxy()
        with (
            patch.object(ai_service, "MAX_COMPANION_CHUNKS", 8),
            patch.object(ai_service, "_call_gemini", side_effect=lambda *a, **kw: (captured_8.append(a[0]), proxy_8(*a, **kw))[1]),
        ):
            out_8 = ai_service.generate_study_companion(pdf_text, "ten.pdf")

        self.assertEqual(out_8.total_chunks, 10)
        self.assertEqual(out_8.chunks_processed, 8)
        self.assertIn("[Note: Synthesized first 8 of 10 document parts.]", captured_8[-1])

        res_8 = evaluate_fixture(corpus, max_companion_chunks=8)
        res_4 = evaluate_fixture(corpus, max_companion_chunks=4)
        self.assertEqual(res_8["study_companion_metrics"]["chapter_coverage_proxy_count"], 8)
        self.assertEqual(res_8["study_companion_metrics"]["chapter_coverage_proxy_pct"], 80.0)
        self.assertEqual(res_4["study_companion_metrics"]["chapter_coverage_proxy_count"], 4)
        self.assertEqual(res_4["study_companion_metrics"]["chapter_coverage_proxy_pct"], 40.0)
        self.assertEqual(res_8["rag_grounding_metrics"]["citation_accuracy_pct"], 100.0)
        self.assertEqual(res_4["rag_grounding_metrics"]["citation_accuracy_pct"], 100.0)

    def test_separated_rag_citation_grounding_and_temp_cleanup(self) -> None:
        corpus = build_chapter_pdf(8)
        topics = [
            ai_service.LearningTopicItem(
                name=CHAPTER_SPECS[idx][0],
                description=f"Study topic {CHAPTER_SPECS[idx][0]}",
                search_query=f"{CHAPTER_SPECS[idx][0]} tutorial",
                level="Intermediate",
            )
            for idx in (0, 3, 5, 7)  # Spans chunk 1..8 including Chapters 6 and 8
        ]

        temp_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        store = ChromaVectorStore(persist_directory=temp_dir.name)
        try:
            rag = RagService(vector_store=store, embedding_service=BenchmarkEmbeddingService())
            page_lists = rag.resolve_topic_pages(
                topics=topics,
                document_id="bench_sep_doc",
                pdf_bytes=corpus.pdf_bytes,
                filename="eight.pdf",
                user_id="bench_user",
            )
            for topic, pages in zip(topics, page_lists):
                expected_start, expected_end = corpus.chapter_page_ranges[topic.name]
                self.assertTrue(pages, f"Expected page citations for {topic.name}")
                self.assertTrue(all(expected_start <= p <= expected_end for p in pages))
            del_res = rag.delete_document("bench_sep_doc", user_id="bench_user")
            self.assertGreater(del_res.deleted_chunks, 0)
            self.assertFalse(rag.get_status("bench_sep_doc", user_id="bench_user").indexed)
        finally:
            store.close()
            temp_dir.cleanup()

    def test_full_benchmark_suite_runs_cleanly_offline(self) -> None:
        report = run_study_companion_benchmark()
        self.assertEqual(report["production_default"], 8)
        self.assertEqual(len(report["fixtures"]), 4)
        self.assertEqual(
            [item["fixture_id"] for item in report["fixtures"]],
            ["bfs_dfs_1ch", "synthetic_3ch", "synthetic_8ch", "synthetic_10ch"],
        )


if __name__ == "__main__":
    unittest.main()
