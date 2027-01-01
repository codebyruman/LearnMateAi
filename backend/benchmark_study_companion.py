"""
Offline deterministic benchmark comparing MAX_COMPANION_CHUNKS = 8 vs 4
for Study Companion generation and separated RAG topic-to-page grounding.
Makes zero real Gemini API calls and incurs zero external service costs.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
import hashlib
import json
import math
import os
import re
import tempfile
import time
from unittest.mock import patch

import pymupdf

import ai_service
from rag.embedding_service import EMBEDDING_DIMENSIONS
from rag.retrieval_service import RagService
from rag.vector_store import ChromaVectorStore

CHAPTER_SPECS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("CPU Scheduling", ("cpu_scheduling", "roundrobin", "turnaround", "dispatcher", "preemptive")),
    ("Virtual Memory", ("virtual_memory", "pagefault", "thrashing", "tlbcache", "framealloc")),
    ("Database Indexing", ("db_indexing", "btreeindex", "acidcommit", "lockmanager", "writeahead")),
    ("Computer Networks", ("net_routing", "tcpcongestion", "subnetmask", "handshake", "packetloss")),
    ("Neural Networks", ("neural_nets", "perceptron", "backprop", "gradientstep", "activationfn")),
    ("Compiler Design", ("compiler_ast", "lexicalscan", "parsertree", "bytecode", "regalloc")),
    ("Cryptography", ("crypto_cipher", "rsakeypair", "aesblock", "sha256digest", "diffiehellman")),
    ("Distributed Systems", ("dist_consensus", "raftleader", "paxosquorum", "replication", "failover")),
    ("Molecular Biology", ("cell_biology", "mitochondria", "atpsynthase", "glycolysis", "ribosome")),
    ("Quantum Mechanics", ("quantum_state", "hamiltonian", "wavefunction", "superposition", "eigenvalue")),
)

_CHAPTER_TAG_RE = re.compile(r"\[CHAPTER\s+(\d+):\s+([^\]]+)\]")


@dataclass(frozen=True)
class CorpusSpec:
    """Metadata describing a benchmark PDF fixture and chapter ground truth."""

    fixture_id: str
    description: str
    pdf_bytes: bytes
    extracted_chars: int
    total_pages: int
    chapter_titles: tuple[str, ...]
    chapter_page_ranges: dict[str, tuple[int, int]]


class BenchmarkEmbeddingService:
    """Deterministic orthogonal chapter-keyword embedder for offline RAG evaluation."""

    model_name = "offline-benchmark-embedder"
    dimensions = EMBEDDING_DIMENSIONS

    def _embed_text(self, text: str) -> list[float]:
        lower = text.lower()
        vec = [0.0] * self.dimensions
        matched = False
        for idx, (title, keywords) in enumerate(CHAPTER_SPECS):
            score = 2.0 if title.lower() in lower else 0.0
            score += float(sum(1 for kw in keywords if kw in lower))
            if score > 0:
                vec[idx] = score
                matched = True
        if any(k in lower for k in ("bfs", "dfs", "traversal", "breadth-first", "depth-first")):
            vec[10] = 2.0
            matched = True
        if not matched:
            digest = hashlib.sha256(lower.encode("utf-8")).digest()
            vec[20 + (digest[0] % (self.dimensions - 20))] = 1.0
        norm = math.sqrt(sum(v * v for v in vec)) or 1.0
        return [v / norm for v in vec]

    def embed_documents(
        self, texts: list[str], title: str | None = None
    ) -> list[list[float]]:
        _ = title
        return [self._embed_text(t) for t in texts]

    def embed_query(self, text: str) -> list[float]:
        return self._embed_text(text)


def build_chapter_pdf(
    chapter_count: int,
    *,
    pages_per_chapter: int = 2,
    chars_per_chapter_target: int = 54000,
) -> CorpusSpec:
    """Build a reproducible in-memory multi-chapter PDF hitting exact chunk splits."""
    if chapter_count < 1 or chapter_count > len(CHAPTER_SPECS):
        raise ValueError(f"chapter_count must be between 1 and {len(CHAPTER_SPECS)}")

    doc = pymupdf.open()
    chapter_titles: list[str] = []
    chapter_page_ranges: dict[str, tuple[int, int]] = {}
    current_page = 1

    for ch_idx in range(chapter_count):
        title, keywords = CHAPTER_SPECS[ch_idx]
        chapter_titles.append(title)
        start_page = current_page
        kw_line = " ".join(keywords)
        unit = (
            f"[CHAPTER {ch_idx + 1}: {title}] Core concepts cover {kw_line}. "
            f"Detailed analysis explains {keywords[0]}, {keywords[1]}, and {keywords[2]}.\n"
        )
        chars_per_page = chars_per_chapter_target // pages_per_chapter
        lines_per_page = max(1, chars_per_page // len(unit))

        for _ in range(pages_per_chapter):
            page = doc.new_page(width=792, height=max(5200, lines_per_page * 24 + 200))
            block = unit * lines_per_page
            page.insert_text((36, 48), block, fontsize=7)
            current_page += 1

        chapter_page_ranges[title] = (start_page, current_page - 1)

    pdf_bytes = doc.tobytes()
    doc.close()

    extracted = ai_service.extract_pdf_text if hasattr(ai_service, "extract_pdf_text") else None
    if extracted is None:
        from pdf_service import extract_pdf_text
        text = extract_pdf_text(pdf_bytes)
    else:
        text = extracted(pdf_bytes)

    return CorpusSpec(
        fixture_id=f"synthetic_{chapter_count}ch",
        description=f"Deterministic {chapter_count}-chapter textbook fixture ({len(pdf_bytes)} bytes)",
        pdf_bytes=pdf_bytes,
        extracted_chars=len(text),
        total_pages=current_page - 1,
        chapter_titles=tuple(chapter_titles),
        chapter_page_ranges=chapter_page_ranges,
    )


def build_single_chunk_pdf() -> CorpusSpec:
    """Build a deterministic 2-page 1-chunk lecture handout PDF (BFS & DFS traversal)."""
    from pdf_service import extract_pdf_text

    doc = pymupdf.open()
    page1 = doc.new_page()
    page1.insert_text(
        (48, 60),
        "[CHAPTER 1: BFS & DFS Traversal]\n"
        "Breadth-First Search (BFS) explores graph vertices level by level using a FIFO queue.\n"
        "It guarantees shortest paths in unweighted graphs and tracks visited vertices.\n",
        fontsize=10,
    )
    page2 = doc.new_page()
    page2.insert_text(
        (48, 60),
        "[CHAPTER 1: BFS & DFS Traversal]\n"
        "Depth-First Search (DFS) explores as deep as possible using recursion or an explicit stack.\n"
        "Applications include topological sorting, cycle detection, and connected components.\n",
        fontsize=10,
    )
    pdf_bytes = doc.tobytes()
    doc.close()

    text = extract_pdf_text(pdf_bytes)
    return CorpusSpec(
        fixture_id="bfs_dfs_1ch",
        description=f"Deterministic 1-chunk lecture handout PDF ({len(pdf_bytes)} bytes, 2 pages)",
        pdf_bytes=pdf_bytes,
        extracted_chars=len(text),
        total_pages=2,
        chapter_titles=("BFS & DFS Traversal",),
        chapter_page_ranges={"BFS & DFS Traversal": (1, 2)},
    )


def build_default_corpus() -> list[CorpusSpec]:
    """Return the 4-tier offline evaluation corpus (1, 3, 8, and 10 chunks)."""
    return [
        build_single_chunk_pdf(),
        build_chapter_pdf(3),
        build_chapter_pdf(8),
        build_chapter_pdf(10),
    ]


class OfflineGeminiProxy:
    """
    Deterministic offline proxy for `ai_service._call_gemini`.
    Records call counts and exact prompt character budgets while deriving digests
    and topics strictly from text actually present in each Gemini prompt.
    """

    def __init__(self) -> None:
        self.digest_calls = 0
        self.synthesis_calls = 0
        self.prompt_chars: list[int] = []

    def __call__(
        self,
        prompt: str,
        failure_prefix: str,
        response_mime_type: str | None = None,
        max_output_tokens: int | None = None,
    ) -> str:
        self.prompt_chars.append(len(prompt))

        if response_mime_type != "application/json":
            self.digest_calls += 1
            seen = self._extract_chapters(prompt)
            if not seen:
                return "- BFS & DFS graph traversal lecture summary"
            lines = []
            for ch_num, title in seen:
                _, kws = CHAPTER_SPECS[ch_num - 1]
                lines.append(f"- [CHAPTER {ch_num}: {title}] Key terms: {', '.join(kws)}")
            return "\n".join(lines)

        self.synthesis_calls += 1
        seen = self._extract_chapters(prompt)
        if corpus_is_bfs := (not seen or (len(seen) == 1 and seen[0][1] == "BFS & DFS Traversal")):
            _ = corpus_is_bfs
            topics = [
                {
                    "name": "BFS & DFS Traversal",
                    "description": "Graph traversal using FIFO queues (BFS) and stacks (DFS).",
                    "search_query": "bfs dfs graph traversal explained",
                    "level": "Beginner",
                }
            ]
            concepts = [
                {"title": "BFS & DFS Traversal", "explanation": "Breadth-first uses a queue; depth-first uses recursion/stack."}
            ]
        else:
            # Select up to 5 evenly spaced chapters present in source_material (matches 3-5 topic rule)
            if len(seen) <= 5:
                picked = seen
            else:
                step = (len(seen) - 1) / 4.0
                picked = [seen[round(i * step)] for i in range(5)]
            topics = [
                {
                    "name": title,
                    "description": f"Offline proxy topic extracted for Chapter {ch_num}: {title}.",
                    "search_query": f"{title.lower()} tutorial explained",
                    "level": "Intermediate",
                }
                for ch_num, title in picked
            ]
            concepts = [
                {"title": title, "explanation": f"Coverage proxy from Chapter {ch_num} context."}
                for ch_num, title in seen
            ]

        payload = {
            "summary": {
                "title": "Offline Benchmark Study Summary",
                "overview": f"Proxy summary grounded across {len(concepts)} received section(s).",
                "introduction": "Deterministic offline synthesis.",
                "important_concepts": concepts,
                "key_points": [f"Covered chapter: {c['title']}" for c in concepts],
                "definitions": [],
                "examples": [],
                "formulas_or_terms": [],
                "revision_notes": ["Review all covered chapters before assessment."],
            },
            "topics": topics,
        }
        return json.dumps(payload)

    @staticmethod
    def _extract_chapters(text: str) -> list[tuple[int, str]]:
        seen: list[tuple[int, str]] = []
        seen_nums: set[int] = set()
        for num_s, title in _CHAPTER_TAG_RE.findall(text):
            num = int(num_s)
            if num not in seen_nums:
                seen_nums.add(num)
                seen.append((num, title.strip()))
        return seen


def evaluate_fixture(
    corpus: CorpusSpec,
    max_companion_chunks: int,
) -> dict:
    """
    Evaluate one corpus fixture at a given `MAX_COMPANION_CHUNKS` ceiling.
    Separates Stage 1 (Study Companion chunk selection) metrics cleanly from
    Stage 2 (RAG topic-to-page citation grounding) metrics.
    """
    from pdf_service import extract_pdf_text

    t0 = time.perf_counter()
    pdf_text = extract_pdf_text(corpus.pdf_bytes)
    t_extract = (time.perf_counter() - t0) * 1000.0

    t1 = time.perf_counter()
    raw_chunks = ai_service.split_into_page_chunks(pdf_text, ai_service.MAX_PDF_CONTEXT_CHARS)
    t_split = (time.perf_counter() - t1) * 1000.0

    active_chunks = raw_chunks[:max_companion_chunks]
    chapters_present_in_active = {
        int(m[0])
        for chunk in active_chunks
        for m in _CHAPTER_TAG_RE.findall(chunk)
    }
    if corpus.fixture_id == "bfs_dfs_1ch":
        covered_chapter_count = 1 if active_chunks else 0
    else:
        covered_chapter_count = len(chapters_present_in_active)

    gemini_proxy = OfflineGeminiProxy()
    truncation_notice_detected = len(raw_chunks) > len(active_chunks)

    t2 = time.perf_counter()
    with (
        patch.object(ai_service, "MAX_COMPANION_CHUNKS", max_companion_chunks),
        patch.object(ai_service, "_call_gemini", side_effect=gemini_proxy),
    ):
        companion_out = ai_service.generate_study_companion(
            pdf_text=pdf_text,
            document_name=f"{corpus.fixture_id}.pdf",
        )
    t_companion_cpu = (time.perf_counter() - t2) * 1000.0

    total_prompt_chars = sum(gemini_proxy.prompt_chars)
    estimated_input_tokens = round(total_prompt_chars / 4)
    total_gemini_calls = gemini_proxy.digest_calls + gemini_proxy.synthesis_calls
    concept_titles = {c.title for c in companion_out.summary.important_concepts}
    topic_titles = {t.name for t in companion_out.topics}

    # --- Stage 2: Separate RAG Topic-to-Page Citation Grounding ---
    temp_dir = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
    try:
        store = ChromaVectorStore(persist_directory=temp_dir.name)
        embedder = BenchmarkEmbeddingService()
        rag = RagService(vector_store=store, embedding_service=embedder)

        doc_id = f"bench_{corpus.fixture_id}_k{max_companion_chunks}"
        t3 = time.perf_counter()
        idx_res = rag.index_document(
            pdf_bytes=corpus.pdf_bytes,
            filename=f"{corpus.fixture_id}.pdf",
            document_id=doc_id,
            user_id="benchmark_user",
        )
        t_rag_index = (time.perf_counter() - t3) * 1000.0

        t4 = time.perf_counter()
        page_lists = rag.resolve_topic_pages(
            topics=companion_out.topics,
            document_id=doc_id,
            pdf_bytes=corpus.pdf_bytes,
            filename=f"{corpus.fixture_id}.pdf",
            user_id="benchmark_user",
        )
        t_rag_lookup = (time.perf_counter() - t4) * 1000.0
        store.close()
    finally:
        temp_dir.cleanup()

    topics_with_pages = sum(1 for pages in page_lists if pages)
    correct_citations = 0
    for topic, pages in zip(companion_out.topics, page_lists):
        expected_range = corpus.chapter_page_ranges.get(topic.name)
        if expected_range and pages and all(expected_range[0] <= p <= expected_range[1] for p in pages):
            correct_citations += 1

    # Analytical latency projection ONLY (not measured live network latency):
    # Sequential HTTP round-trips against Gemini Flash-Lite (~1.5s optimistic, ~2.5s typical, ~4.0s slow).
    analytical_estimates = {
        "estimated_input_tokens_chars_div_4": estimated_input_tokens,
        "projected_gemini_latency_s_optimistic_1_5s_per_call": round(total_gemini_calls * 1.5, 2),
        "projected_gemini_latency_s_typical_2_5s_per_call": round(total_gemini_calls * 2.5, 2),
        "projected_gemini_latency_s_slow_4_0s_per_call": round(total_gemini_calls * 4.0, 2),
        "free_tier_rpm_pressure_5_to_15_rpm": (
            "LOW" if total_gemini_calls <= 2 else ("MODERATE" if total_gemini_calls <= 5 else "HIGH")
        ),
    }

    total_chapters = len(corpus.chapter_titles)
    return {
        "fixture_id": corpus.fixture_id,
        "max_companion_chunks": max_companion_chunks,
        "total_pages": corpus.total_pages,
        "extracted_chars": corpus.extracted_chars,
        "study_companion_metrics": {
            "total_chunks": companion_out.total_chunks,
            "chunks_processed": companion_out.chunks_processed,
            "truncation_expected": truncation_notice_detected,
            "generation_calls_total": total_gemini_calls,
            "digest_calls": gemini_proxy.digest_calls,
            "synthesis_calls": gemini_proxy.synthesis_calls,
            "prompt_chars_sent": total_prompt_chars,
            "chapter_coverage_proxy_count": covered_chapter_count,
            "total_chapters": total_chapters,
            "chapter_coverage_proxy_pct": round((covered_chapter_count / total_chapters) * 100.0, 1),
            "concepts_returned_proxy": len(concept_titles),
            "topics_returned_proxy": len(topic_titles),
            "pdf_extract_ms": round(t_extract, 2),
            "chunk_split_ms": round(t_split, 2),
            "offline_companion_cpu_ms": round(t_companion_cpu, 2),
        },
        "rag_grounding_metrics": {
            "rag_chunks_indexed": idx_res.chunk_count,
            "rag_index_ms": round(t_rag_index, 2),
            "rag_topic_lookup_ms": round(t_rag_lookup, 2),
            "topics_evaluated": len(companion_out.topics),
            "topics_with_citations": topics_with_pages,
            "citations_within_true_chapter_pages": correct_citations,
            "citation_accuracy_pct": (
                round((correct_citations / len(companion_out.topics)) * 100.0, 1)
                if companion_out.topics
                else 0.0
            ),
        },
        "analytical_estimates_not_measured_live": analytical_estimates,
    }


def run_study_companion_benchmark() -> dict:
    """Run complete offline A (8) vs B (4) benchmark across all 4 corpus tiers."""
    corpus = build_default_corpus()
    results = []
    for spec in corpus:
        results.append(
            {
                "fixture_id": spec.fixture_id,
                "description": spec.description,
                "config_a_8_chunks": evaluate_fixture(spec, max_companion_chunks=8),
                "config_b_4_chunks": evaluate_fixture(spec, max_companion_chunks=4),
            }
        )
    return {
        "benchmark": "learnmate_study_companion_max_chunks_a_vs_b",
        "production_default": ai_service.MAX_COMPANION_CHUNKS,
        "mode": "offline_deterministic_proxy",
        "fixtures": results,
    }


if __name__ == "__main__":
    print(json.dumps(run_study_companion_benchmark(), indent=2))
