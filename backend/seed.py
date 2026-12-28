from __future__ import annotations

import sqlite3
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone

from backend.adapters.protocol import (
    CodeSpecDict,
    DiagramSpecDict,
)
from backend.db import connection
from backend.models import Completeness, EventStatus, EventType, SourceType
from backend.services import books as books_service
from backend.services import timeline
from backend.services.errors import NotFoundError


@dataclass(frozen=True)
class DemoBook:
    demo_key: str
    book_id: str
    title: str
    author: str
    source_type: SourceType
    language: str
    description: str
    chapter_count: int


DEMO_BOOKS: dict[str, DemoBook] = {
    "design-of-everyday-things": DemoBook(
        demo_key="design-of-everyday-things",
        book_id="demo_doet",
        title="The Design of Everyday Things",
        author="Don Norman",
        source_type=SourceType.DEMO,
        language="en-IN",
        description=(
            "Design classic, mid-way through Chapter 2 with a walkthrough diagram, "
            "a code listing, saved passages and quiz-ready memory."
        ),
        chapter_count=3,
    ),
    "intro-to-ml": DemoBook(
        demo_key="intro-to-ml",
        book_id="demo_ml",
        title="Introduction to Machine Learning",
        author="Bhashya Demo Notes",
        source_type=SourceType.DEMO,
        language="en-IN",
        description=(
            "Machine learning primer: Chapter 2 has a pipeline diagram and a "
            "gradient-descent code block; Chapter 3 shows Unresolved items."
        ),
        chapter_count=3,
    ),
    "atomic-habits": DemoBook(
        demo_key="atomic-habits",
        book_id="demo_atomic",
        title="Atomic Habits",
        author="James Clear",
        source_type=SourceType.WEB,
        language="en-IN",
        description="Web article preview stopped by a paywall: shows the Paywall / Unresolved state.",
        chapter_count=1,
    ),
}


# The words are what Sarvam Vision made of the picture; the boxes are where its parts are drawn.
ATOMIC_DIAGRAM: DiagramSpecDict = {
    "status": "ready",
    "diagram_type": "cycle",
    "zoom0_text": (
        "This diagram illustrates the habit loop, a psychological model describing how habits are formed and "
        "maintained through a repeating sequence of trigger, motivation, action, and satisfaction. Each iteration "
        "of the cycle makes the behavior more automatic over time."
    ),
    "zoom1_steps": [
        {"step_id": "s1", "region_id": "cue", "bbox": [0.35, 0.127, 0.3, 0.155],
         "text": "Cue: Your phone buzzes. This is the initial trigger that starts the habit loop."},
        {"step_id": "s2", "region_id": "craving", "bbox": [0.658, 0.414, 0.3, 0.155],
         "text": "Craving: You want to know who it is. The cue generates an internal desire or motivation to act."},
        {"step_id": "s3", "region_id": "response", "bbox": [0.35, 0.7, 0.3, 0.155],
         "text": "Response: You pick it up and look. The craving drives the actual behavior or action taken."},
        {"step_id": "s4", "region_id": "reward", "bbox": [0.042, 0.414, 0.3, 0.155],
         "text": "Reward: Your curiosity is satisfied. The response produces a benefit or satisfaction that reinforces the loop."},
    ],
    "regions": [
        {"region_id": "cue", "label": "1. Cue", "bbox": [0.35, 0.127, 0.3, 0.155]},
        {"region_id": "craving", "label": "2. Craving", "bbox": [0.658, 0.414, 0.3, 0.155]},
        {"region_id": "response", "label": "3. Response", "bbox": [0.35, 0.7, 0.3, 0.155]},
        {"region_id": "reward", "label": "4. Reward", "bbox": [0.042, 0.414, 0.3, 0.155]},
    ],
    "unreadable_notes": None,
}

ATOMIC_PREVIEW = [
    ("heading", "Chapter 1 · The Surprising Power of Atomic Habits"),
    ("prose", "This is the public preview of a longer web article about how small habits work."),
    ("prose", "An atomic habit is a routine so small that it feels almost too easy to matter."),
    ("prose", "Reading one page, doing two push-ups or filling a water bottle before bed are all examples."),
    ("heading", "Small gains add up"),
    ("prose", "If you get one percent better at something each day, the gains stack on top of each other."),
    ("prose", "After a year of this, you would be about thirty seven times better than when you started."),
    ("prose", "The same arithmetic works against you when the small daily choice is a poor one."),
    ("prose", "Results arrive late, so the first weeks of a good habit can feel like nothing is happening."),
    ("prose", "Think of an ice cube in a cold room that is slowly getting warmer."),
    ("prose", "Nothing seems to change until the room passes zero degrees, and then the ice begins to melt."),
    ("heading", "Systems matter more than goals"),
    ("prose", "A goal names the result you want, while a system is what you actually do each day."),
    ("prose", "Winners and losers often share the same goal, so the goal alone cannot explain who succeeds."),
    ("prose", "Improving the system keeps you moving after any single goal has been reached."),
    ("heading", "The habit loop"),
    ("prose", "Every habit runs through four stages: a cue, a craving, a response and a reward."),
    ("figure", "Figure 1 · The habit loop, shown with a buzzing phone."),
    ("prose", "To build a good habit, make the cue obvious, the craving attractive, the response easy and the reward satisfying."),
    ("prose", "To break a bad habit, turn each of those around and make it hard to notice and hard to do."),
    ("prose", "The public preview stops here, and the worked examples sit behind a paywall."),
]


def _ago(now: datetime, *, days: float = 0, hours: float = 0, minutes: float = 0) -> str:
    return (now - timedelta(days=days, hours=hours, minutes=minutes)).isoformat()


def _heading(conn: sqlite3.Connection, book_id: str, ch: int, block_id: str, text: str, status: str = "unread") -> None:
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=ch, block_id=block_id, type="heading", raw_text=text, block_status=status
    )


def _prose(conn: sqlite3.Connection, book_id: str, ch: int, block_id: str, text: str, status: str = "unread") -> None:
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=ch, block_id=block_id, type="prose_sentence", raw_text=text,
        block_status=status,
    )


def _citation(conn: sqlite3.Connection, book_id: str, ch: int, block_id: str, text: str, status: str = "unread") -> None:
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=ch, block_id=block_id, type="citation", raw_text=text, block_status=status
    )


def _insert_anchor(
    conn: sqlite3.Connection,
    *,
    anchor_id: str,
    book_id: str,
    block_id: str,
    kind: str,
    spoken_reason: str | None,
    mastery: str,
    created_at: str,
    tested_at: str | None = None,
) -> None:
    chapter_idx = conn.execute(
        "SELECT chapter_idx FROM blocks WHERE block_id = ?", (block_id,)
    ).fetchone()["chapter_idx"]
    conn.execute(
        "INSERT INTO memory_anchors (anchor_id, book_id, chapter_idx, block_id, kind, spoken_reason, "
        "created_at, mastery, tested_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (anchor_id, book_id, chapter_idx, block_id, kind, spoken_reason, created_at, mastery, tested_at),
    )


def _insert_qa(
    conn: sqlite3.Connection,
    *,
    qa_id: str,
    book_id: str,
    block_id: str | None,
    question: str,
    answer: str,
    source: str,
    created_at: str,
    language: str = "en-IN",
) -> None:
    conn.execute(
        "INSERT INTO qa_history (qa_id, book_id, block_id, question, answer, source, language, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        (qa_id, book_id, block_id, question, answer, source, language, created_at),
    )


def _insert_unresolved(
    conn: sqlite3.Connection,
    *,
    item_id: str,
    book_id: str,
    chapter_idx: int,
    block_id: str | None,
    kind: str,
    detail: str,
    created_at: str,
) -> None:
    conn.execute(
        "INSERT INTO unresolved_items (item_id, book_id, chapter_idx, block_id, kind, detail, created_at) "
        "VALUES (?, ?, ?, ?, ?, ?, ?)",
        (item_id, book_id, chapter_idx, block_id, kind, detail, created_at),
    )


def _insert_pref(
    conn: sqlite3.Connection, *, scope: str, book_id: str | None, key: str, value: str, updated_at: str
) -> None:
    conn.execute(
        "INSERT OR IGNORE INTO preferences (scope, book_id, key, value, updated_at) VALUES (?, ?, ?, ?, ?)",
        (scope, book_id, key, value, updated_at),
    )


def _event(
    conn: sqlite3.Connection,
    *,
    event_type: EventType,
    book_id: str,
    block_id: str | None,
    detail: str | None,
    created_at: str,
    status: EventStatus = EventStatus.OK,
) -> None:
    timeline.log_event(
        conn,
        event_type=event_type,
        book_id=book_id,
        block_id=block_id,
        detail=detail,
        status=status,
        created_at=created_at,
    )


def _stamp_book(conn: sqlite3.Connection, book_id: str, *, created_at: str, updated_at: str) -> None:
    conn.execute(
        "UPDATE books SET created_at = ?, updated_at = ? WHERE book_id = ?", (created_at, updated_at, book_id)
    )


DOET_DIAGRAM: DiagramSpecDict = {
    "status": "ready",
    "diagram_type": "cycle",
    "zoom0_text": (
        "A loop that runs from a goal, through planning and execution into the world, then back through "
        "perception and interpretation to compare what happened with what you wanted."
    ),
    "zoom1_steps": [
        {
            "step_id": "s1",
            "text": "The loop starts with a goal: the state you want to reach.",
            "region_id": "goal",
            "bbox": [0.36, 0.05, 0.28, 0.13],
        },
        {
            "step_id": "s2",
            "text": "You turn the goal into an intention and then into a plan of action.",
            "region_id": "plan",
            "bbox": [0.68, 0.22, 0.28, 0.16],
        },
        {
            "step_id": "s3",
            "text": "The plan is carried out as physical actions on the world.",
            "region_id": "execute",
            "bbox": [0.68, 0.60, 0.28, 0.16],
        },
        {
            "step_id": "s4",
            "text": "The world changes, and you perceive the new state through your senses.",
            "region_id": "perceive",
            "bbox": [0.36, 0.80, 0.28, 0.13],
        },
        {
            "step_id": "s5",
            "text": "You interpret what you perceived and compare it with the goal; any mismatch is the gulf of evaluation.",
            "region_id": "evaluate",
            "bbox": [0.04, 0.40, 0.28, 0.20],
        },
    ],
    "regions": [
        {"region_id": "goal", "label": "Goal", "bbox": [0.36, 0.05, 0.28, 0.13]},
        {"region_id": "plan", "label": "Plan", "bbox": [0.68, 0.22, 0.28, 0.16]},
        {"region_id": "execute", "label": "Execute", "bbox": [0.68, 0.60, 0.28, 0.16]},
        {"region_id": "perceive", "label": "Perceive", "bbox": [0.36, 0.80, 0.28, 0.13]},
        {"region_id": "evaluate", "label": "Evaluate", "bbox": [0.04, 0.40, 0.28, 0.20]},
    ],
    "unreadable_notes": None,
}

DOET_CODE: CodeSpecDict = {
    "language": "python",
    "purpose_explanation": (
        "It models a well-designed door: from the hardware fitted to the door it returns the single action "
        "a user should take, so nobody has to guess between push and pull."
    ),
    "raw_code": (
        'def door_action(has_handle: bool, opens_inward: bool) -> str:\n'
        '    """Return the one action the hardware invites."""\n'
        "    if has_handle:\n"
        '        return "pull" if opens_inward else "push"\n'
        '    return "push" if opens_inward else "pull"\n'
    ),
}


def _build_doet(conn: sqlite3.Connection, now: datetime) -> None:
    book_id = "demo_doet"
    books_service.create_book(
        conn,
        book_id=book_id,
        title="The Design of Everyday Things",
        author="Don Norman",
        source_type=SourceType.DEMO,
        language="en-IN",
        status="ready",
        prep_message="Ready to read",
        completeness=Completeness.COMPLETE,
    )
    books_service.insert_chapter(conn, book_id, 1, "The Psychopathology of Everyday Things", outline=None)
    books_service.insert_chapter(
        conn, book_id, 2, "The Psychology of Everyday Actions",
        outline=["The Seven Stages of Action", "Gulfs of Execution and Evaluation", "Designing for Error"],
    )
    books_service.insert_chapter(
        conn, book_id, 3, "Knowledge in the Head and in the World",
        outline=["Knowledge in the World", "Knowledge in the Head"],
    )

    _heading(conn, book_id, 1, "doet_ch1_b001", "Chapter 1 · The Psychopathology of Everyday Things", "read")
    _prose(conn, book_id, 1, "doet_ch1_b002",
           "Everyday objects carry strong signals about how they should be used, and we read those signals without thinking.", "read")
    _prose(conn, book_id, 1, "doet_ch1_b003",
           "A door with a flat plate says push; a handle says pull; a knob says turn.", "read")
    _prose(conn, book_id, 1, "doet_ch1_b004",
           "When an object's signals contradict how it actually works, we blame ourselves instead of the design.", "read")
    _citation(conn, book_id, 1, "doet_ch1_b005",
              "Norman, D. A. (2013). The Design of Everyday Things (Rev. ed.). Basic Books.", "read")

    _heading(conn, book_id, 2, "doet_ch2_b001", "Chapter 2 · The Psychology of Everyday Actions", "read")
    _prose(conn, book_id, 2, "doet_ch2_b002",
           "When we use an object, we form a mental model of how it works, and that model guides every action we take.", "read")
    _prose(conn, book_id, 2, "doet_ch2_b003",
           "The gap between what we want to do and what the object lets us do is the gulf of execution.", "read")
    _prose(conn, book_id, 2, "doet_ch2_b004",
           "The gap between what happened and what we expected to happen is the gulf of evaluation.")
    _prose(conn, book_id, 2, "doet_ch2_b005",
           "Good design closes both gulfs: it makes the right action obvious and it makes the result visible straight away.")
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=2, block_id="doet_ch2_b006", type="diagram",
        raw_text="Figure 2.1 · The seven stages of action, from goal to execution and back to evaluation.",
        asset_url="/assets/demo/doet_ch2_fig1.png", diagram_spec=DOET_DIAGRAM,
    )
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=2, block_id="doet_ch2_b007", type="code",
        raw_text="Listing 2.1 · A small function that decides whether a door asks to be pushed or pulled.",
        code_spec=DOET_CODE,
    )
    _prose(conn, book_id, 2, "doet_ch2_b008",
           "When a door needs a sign that says 'push', the design has already failed; the sign is patching a missing clue.")
    _citation(conn, book_id, 2, "doet_ch2_b009",
              "Norman, D. A. (2013). The Design of Everyday Things (Rev. ed.), Chapter 2. Basic Books.")
    _prose(conn, book_id, 2, "doet_ch2_b010",
           "Treating actions as a loop shows designers exactly where users get stuck: while planning, while acting, or while reading the feedback.")

    _heading(conn, book_id, 3, "doet_ch3_b001", "Chapter 3 · Knowledge in the Head and in the World")
    _prose(conn, book_id, 3, "doet_ch3_b002", "Some knowledge lives in the world as signs, labels, and physical constraints.")
    _prose(conn, book_id, 3, "doet_ch3_b003", "Some knowledge lives in the head as memory and rules of thumb.")
    _prose(conn, book_id, 3, "doet_ch3_b004",
           "Good design puts the knowledge where the user needs it at the moment of action.")

    books_service.update_progress(conn, book_id, 2, "doet_ch2_b004")
    _stamp_book(conn, book_id, created_at=_ago(now, days=9), updated_at=_ago(now, minutes=15))

    _insert_pref(conn, scope="always", book_id=None, key="mode", value="busy", updated_at=_ago(now, days=1, hours=4))
    _insert_pref(conn, scope="always", book_id=None, key="pace", value="normal", updated_at=_ago(now, days=4))
    _insert_pref(conn, scope="always", book_id=None, key="explanation_language", value="en-IN", updated_at=_ago(now, days=4))
    _insert_pref(conn, scope="book", book_id=book_id, key="mode", value="normal", updated_at=_ago(now, days=1, hours=2))

    _insert_anchor(
        conn, anchor_id="anc_doet_001", book_id=book_id, block_id="doet_ch2_b003", kind="saved",
        spoken_reason="The gulf of execution is the gap between what I want to do and what the object lets me do.",
        mastery="solid", created_at=_ago(now, days=1, hours=6), tested_at=_ago(now, hours=20),
    )
    _insert_anchor(
        conn, anchor_id="anc_doet_002", book_id=book_id, block_id="doet_ch2_b005", kind="saved",
        spoken_reason="Good design closes both gulfs.", mastery="untested",
        created_at=_ago(now, days=1, hours=3),
    )
    _insert_anchor(
        conn, anchor_id="anc_doet_003", book_id=book_id, block_id="doet_ch2_b006", kind="saved",
        spoken_reason="The seven stages of action loop.", mastery="shaky",
        created_at=_ago(now, hours=18), tested_at=_ago(now, hours=17),
    )
    _insert_anchor(
        conn, anchor_id="anc_doet_004", book_id=book_id, block_id="doet_ch2_b008", kind="qa_friction",
        spoken_reason="A 'push' sign means the door design already failed.", mastery="untested",
        created_at=_ago(now, hours=3),
    )

    _insert_qa(
        conn, qa_id="qa_doet_001", book_id=book_id, block_id="doet_ch2_b004",
        question="What is the gulf of evaluation?",
        answer="It is the gap between what actually happened and what you expected to happen; clear feedback closes it.",
        source="book", created_at=_ago(now, days=1, hours=5),
    )
    _insert_qa(
        conn, qa_id="qa_doet_002", book_id=book_id, block_id="doet_ch2_b006",
        question="Why does the seven-stage loop matter for design?",
        answer="It shows where users get stuck: forming a goal, planning, acting, or perceiving and interpreting the result.",
        source="book", created_at=_ago(now, hours=8),
    )
    _insert_qa(
        conn, qa_id="qa_doet_003", book_id=book_id, block_id="doet_ch2_b008",
        question="Do other designers agree that a push sign on a door is a failure?",
        answer="Yes. Many usability writers make the same point: a 'push' sign usually compensates for a handle or plate that gives the wrong clue.",
        source="web_search", created_at=_ago(now, hours=5),
    )

    _event(conn, event_type=EventType.READ_FINISHED, book_id=book_id, block_id="doet_ch1_b005",
           detail="Chapter 1", created_at=_ago(now, days=2, hours=4))
    _event(conn, event_type=EventType.SAVE_PASSAGE, book_id=book_id, block_id="doet_ch2_b003",
           detail="'The gap between what we want to do and what the object lets us do…'",
           created_at=_ago(now, days=1, hours=6))
    _event(conn, event_type=EventType.QUESTION_ASKED, book_id=book_id, block_id="doet_ch2_b004",
           detail="'What is the gulf of evaluation?'", created_at=_ago(now, days=1, hours=5))
    _event(conn, event_type=EventType.PREFERENCE_SET, book_id=book_id, block_id=None,
           detail="mode = busy", created_at=_ago(now, days=1, hours=4))
    _event(conn, event_type=EventType.MODE_CHANGED, book_id=book_id, block_id=None,
           detail="Normal → Busy", created_at=_ago(now, days=1, hours=4))
    _event(conn, event_type=EventType.SAVE_PASSAGE, book_id=book_id, block_id="doet_ch2_b005",
           detail="'Good design closes both gulfs…'", created_at=_ago(now, days=1, hours=3))
    _event(conn, event_type=EventType.PREFERENCE_SET, book_id=book_id, block_id=None,
           detail="mode = normal", created_at=_ago(now, days=1, hours=2))
    _event(conn, event_type=EventType.MODE_CHANGED, book_id=book_id, block_id=None,
           detail="Busy → Normal", created_at=_ago(now, days=1, hours=2))
    _event(conn, event_type=EventType.TOOL_FAILED, book_id=book_id, block_id="doet_ch2_b005",
           detail="Web search timed out after 10s", created_at=_ago(now, hours=22), status=EventStatus.FAILED)
    _event(conn, event_type=EventType.SAVE_PASSAGE, book_id=book_id, block_id="doet_ch2_b006",
           detail="'The seven stages of action loop…'", created_at=_ago(now, hours=18))
    _event(conn, event_type=EventType.QUESTION_ASKED, book_id=book_id, block_id="doet_ch2_b006",
           detail="'Why does the seven-stage loop matter for design?'", created_at=_ago(now, hours=8))
    _event(conn, event_type=EventType.QUESTION_ASKED, book_id=book_id, block_id="doet_ch2_b008",
           detail="'Do other designers agree that a push sign on a door is a failure?'", created_at=_ago(now, hours=5))
    _event(conn, event_type=EventType.SAVE_PASSAGE, book_id=book_id, block_id="doet_ch2_b008",
           detail="'A push sign means the door design already failed…'", created_at=_ago(now, hours=3))


ML_DIAGRAM: DiagramSpecDict = {
    "status": "ready",
    "diagram_type": "pipeline",
    "zoom0_text": (
        "A left-to-right pipeline that turns raw data into features, feeds them to a model, and produces "
        "a prediction whose loss is measured against the true value."
    ),
    "zoom1_steps": [
        {
            "step_id": "s1",
            "text": "Raw data is collected as rows of examples, each with input values and, for supervised learning, a target.",
            "region_id": "data",
            "bbox": [0.03, 0.32, 0.18, 0.30],
        },
        {
            "step_id": "s2",
            "text": "Features are the measurements the model is allowed to see, chosen or engineered from the raw data.",
            "region_id": "features",
            "bbox": [0.27, 0.32, 0.18, 0.30],
        },
        {
            "step_id": "s3",
            "text": "The model applies its current parameters to the features to produce a prediction.",
            "region_id": "model",
            "bbox": [0.51, 0.32, 0.18, 0.30],
        },
        {
            "step_id": "s4",
            "text": "The prediction is compared with the true value to compute the loss, which tells the model how wrong it was.",
            "region_id": "loss",
            "bbox": [0.74, 0.60, 0.24, 0.28],
        },
    ],
    "regions": [
        {"region_id": "data", "label": "Raw data", "bbox": [0.03, 0.32, 0.18, 0.30]},
        {"region_id": "features", "label": "Features", "bbox": [0.27, 0.32, 0.18, 0.30]},
        {"region_id": "model", "label": "Model", "bbox": [0.51, 0.32, 0.18, 0.30]},
        {"region_id": "prediction", "label": "Prediction", "bbox": [0.74, 0.16, 0.24, 0.26]},
        {"region_id": "loss", "label": "Loss vs. true value", "bbox": [0.74, 0.60, 0.24, 0.28]},
    ],
    "unreadable_notes": None,
}

ML_CODE: CodeSpecDict = {
    "language": "python",
    "purpose_explanation": (
        "It fits a straight line to a small dataset: starting from a slope and intercept of zero, it repeatedly "
        "nudges both parameters in the direction that reduces the mean squared error."
    ),
    "raw_code": (
        "def fit_line(xs, ys, epochs=1000, lr=0.01):\n"
        "    slope, intercept = 0.0, 0.0\n"
        "    n = len(xs)\n"
        "    for _ in range(epochs):\n"
        "        errors = [slope * x + intercept - y for x, y in zip(xs, ys)]\n"
        "        slope -= lr * (2 / n) * sum(e * x for e, x in zip(errors, xs))\n"
        "        intercept -= lr * (2 / n) * sum(errors)\n"
        "    return slope, intercept\n"
    ),
}

ML_UNAVAILABLE_DIAGRAM: DiagramSpecDict = {
    "status": "unavailable",
    "diagram_type": "chart",
    "zoom0_text": (
        "A chart comparing three loss curves; the axis labels and legend are too blurred to read, so the "
        "individual curves cannot be described reliably."
    ),
    "zoom1_steps": [],
    "regions": [],
    "unreadable_notes": "Axis labels, tick values, and the legend are illegible.",
}


def _build_ml(conn: sqlite3.Connection, now: datetime) -> None:
    book_id = "demo_ml"
    books_service.create_book(
        conn,
        book_id=book_id,
        title="Introduction to Machine Learning",
        author="Bhashya Demo Notes",
        source_type=SourceType.DEMO,
        language="en-IN",
        status="ready",
        prep_message="Ready to read",
        completeness=Completeness.COMPLETE,
    )
    books_service.insert_chapter(
        conn, book_id, 1, "What Is Machine Learning?",
        outline=["From Rules to Examples", "Supervised vs. Unsupervised Learning"],
    )
    books_service.insert_chapter(
        conn, book_id, 2, "Linear Regression",
        outline=["Fitting a Line", "Loss and Error", "The Role of Gradient Descent"],
    )
    books_service.insert_chapter(
        conn, book_id, 3, "Gradient Descent", outline=["Loss Landscapes", "Choosing a Learning Rate"]
    )

    _heading(conn, book_id, 1, "ml_ch1_b001", "Chapter 1 · What Is Machine Learning?", "read")
    _prose(conn, book_id, 1, "ml_ch1_b002",
           "A traditional program follows rules written by hand; a machine learning model learns its rules from examples.", "read")
    _prose(conn, book_id, 1, "ml_ch1_b003",
           "In supervised learning, every training example comes with the answer we want the model to predict.", "read")
    _prose(conn, book_id, 1, "ml_ch1_b004",
           "In unsupervised learning, the model looks for structure in data that has no labels.", "read")
    _citation(conn, book_id, 1, "ml_ch1_b005",
              "Bhashya Demo Notes (2026). Introduction to Machine Learning, Chapter 1.", "read")

    _heading(conn, book_id, 2, "ml_ch2_b001", "Chapter 2 · Linear Regression", "read")
    _prose(conn, book_id, 2, "ml_ch2_b002",
           "Linear regression predicts a number by fitting a straight line through the training data.", "read")
    _prose(conn, book_id, 2, "ml_ch2_b003",
           "The line is described by a slope and an intercept, and learning means choosing good values for both.")
    _prose(conn, book_id, 2, "ml_ch2_b004",
           "For every example, the error is the distance between the predicted value and the true value.")
    _prose(conn, book_id, 2, "ml_ch2_b005",
           "The mean squared error averages the squares of those distances, so large mistakes are punished harder.")
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=2, block_id="ml_ch2_b006", type="diagram",
        raw_text="Figure 2.1 · The supervised learning pipeline, from raw data to a prediction and a loss.",
        asset_url="/assets/demo/ml_ch2_fig1.png", diagram_spec=ML_DIAGRAM,
    )
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=2, block_id="ml_ch2_b007", type="code",
        raw_text="Listing 2.1 · Fitting a line with gradient descent.",
        code_spec=ML_CODE,
    )
    _citation(conn, book_id, 2, "ml_ch2_b008",
              "Bhashya Demo Notes (2026). Introduction to Machine Learning, Chapter 2.")

    _heading(conn, book_id, 3, "ml_ch3_b001", "Chapter 3 · Gradient Descent", "read")
    _prose(conn, book_id, 3, "ml_ch3_b002",
           "Gradient descent walks downhill on the loss surface by taking small steps opposite the gradient.", "read")
    _prose(conn, book_id, 3, "ml_ch3_b003",
           "The learning rate sets the step size: too small and training crawls, too large and it overshoots.", "read")
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=3, block_id="ml_ch3_b004", type="diagram",
        raw_text="Figure 3.1 · Loss curves for three different learning rates.",
        asset_url=None, diagram_spec=ML_UNAVAILABLE_DIAGRAM, block_status="unavailable",
    )
    books_service.insert_block(
        conn, book_id=book_id, chapter_idx=3, block_id="ml_ch3_b005", type="table",
        raw_text="Table 3.1 · Learning rate versus training behaviour (comparison table).",
        block_status="skipped",
    )
    _citation(conn, book_id, 3, "ml_ch3_b006",
              "Bhashya Demo Notes (2026). Introduction to Machine Learning, Chapter 3.")

    books_service.update_progress(conn, book_id, 2, "ml_ch2_b003")
    _stamp_book(conn, book_id, created_at=_ago(now, days=5), updated_at=_ago(now, minutes=30))

    _insert_unresolved(
        conn, item_id="unres_ml_001", book_id=book_id, chapter_idx=3, block_id="ml_ch3_b004",
        kind="unreadable", detail="Figure 3.1 could not be read: the axis labels and legend are illegible.",
        created_at=_ago(now, hours=3),
    )
    _insert_unresolved(
        conn, item_id="unres_ml_002", book_id=book_id, chapter_idx=3, block_id="ml_ch3_b005",
        kind="skipped", detail="Skipped the comparison table during narration.",
        created_at=_ago(now, hours=3, minutes=-2),
    )

    _insert_anchor(
        conn, anchor_id="anc_ml_001", book_id=book_id, block_id="ml_ch2_b004", kind="saved",
        spoken_reason="The error is the distance between the prediction and the true value.",
        mastery="untested", created_at=_ago(now, hours=6),
    )
    _insert_anchor(
        conn, anchor_id="anc_ml_002", book_id=book_id, block_id="ml_ch2_b007", kind="saved",
        spoken_reason="Gradient descent nudges slope and intercept to lower the mean squared error.",
        mastery="shaky", created_at=_ago(now, hours=4), tested_at=_ago(now, hours=3),
    )
    _insert_anchor(
        conn, anchor_id="anc_ml_003", book_id=book_id, block_id="ml_ch3_b004", kind="qa_friction",
        spoken_reason="The loss-curve figure was unreadable; why does a lower learning rate look smoother?",
        mastery="untested", created_at=_ago(now, hours=1, minutes=5),
    )

    _insert_qa(
        conn, qa_id="qa_ml_001", book_id=book_id, block_id="ml_ch2_b007",
        question="What does this code do?",
        answer="It fits a straight line by starting from zero and repeatedly nudging the slope and intercept to reduce the mean squared error.",
        source="book", created_at=_ago(now, hours=5),
    )
    _insert_qa(
        conn, qa_id="qa_ml_002", book_id=book_id, block_id="ml_ch3_b004",
        question="Why couldn't the loss-curve chart be explained?",
        answer="The axis labels and legend were illegible, so the numbers and the learning rate for each curve could not be read reliably.",
        source="book", created_at=_ago(now, minutes=55),
    )

    _event(conn, event_type=EventType.READ_FINISHED, book_id=book_id, block_id="ml_ch1_b005",
           detail="Chapter 1", created_at=_ago(now, days=4))
    _event(conn, event_type=EventType.SAVE_PASSAGE, book_id=book_id, block_id="ml_ch2_b004",
           detail="'For every example, the error is the distance…'", created_at=_ago(now, days=3))
    _event(conn, event_type=EventType.QUESTION_ASKED, book_id=book_id, block_id="ml_ch2_b007",
           detail="'What does this code do?'", created_at=_ago(now, hours=5))
    _event(conn, event_type=EventType.SAVE_PASSAGE, book_id=book_id, block_id="ml_ch2_b007",
           detail="'Gradient descent nudges slope and intercept…'", created_at=_ago(now, hours=4))
    _event(conn, event_type=EventType.BLOCK_UNAVAILABLE, book_id=book_id, block_id="ml_ch3_b004",
           detail="Figure 3.1 · loss curves", created_at=_ago(now, hours=3))


def _build_atomic(conn: sqlite3.Connection, now: datetime) -> None:
    book_id = "demo_atomic"
    books_service.create_book(
        conn,
        book_id=book_id,
        title="Atomic Habits",
        author="James Clear",
        source_type=SourceType.WEB,
        source_url="https://example.com/atomic-habits/preview",
        language="en-IN",
        status="ready",
        prep_message="Preview only · page is behind a paywall",
        completeness=Completeness.PAYWALL,
        created_at=_ago(now, days=1),
        updated_at=_ago(now, hours=20),
    )
    books_service.insert_chapter(conn, book_id, 1, "The Surprising Power of Atomic Habits", outline=None)
    number = 0
    for kind, text in ATOMIC_PREVIEW:
        number += 1
        # why: the server caches audio by block id, so new text must not reuse the old ids
        block_id = f"atomic_ch1_p{number:03d}"
        if kind == "figure":
            books_service.insert_block(
                conn, book_id=book_id, chapter_idx=1, block_id=block_id, type="diagram", raw_text=text,
                asset_url="/assets/demo/atomic_ch1_fig1.png", diagram_spec=ATOMIC_DIAGRAM,
            )
        elif kind == "heading":
            _heading(conn, book_id, 1, block_id, text)
        else:
            _prose(conn, book_id, 1, block_id, text)

    _insert_unresolved(
        conn, item_id="unres_atomic_001", book_id=book_id, chapter_idx=1, block_id=None, kind="paywall",
        detail="This page is behind a paywall; only the opening preview could be imported.",
        created_at=_ago(now, hours=20),
    )
    _event(conn, event_type=EventType.BLOCK_UNAVAILABLE, book_id=book_id, block_id=None,
           detail="Paywall stopped the import after the opening preview", created_at=_ago(now, hours=20))


_BUILDERS: dict[str, Callable[[sqlite3.Connection, datetime], None]] = {
    "design-of-everyday-things": _build_doet,
    "intro-to-ml": _build_ml,
    "atomic-habits": _build_atomic,
}


def list_demo_books(conn: sqlite3.Connection) -> list[dict]:
    rows = conn.execute("SELECT book_id FROM books").fetchall()
    in_library = {row["book_id"] for row in rows}
    return [
        {
            "demo_key": spec.demo_key,
            "book_id": spec.book_id,
            "title": spec.title,
            "author": spec.author,
            "source_type": spec.source_type.value,
            "language": spec.language,
            "chapter_count": spec.chapter_count,
            "description": spec.description,
            "in_library": spec.book_id in in_library,
        }
        for spec in DEMO_BOOKS.values()
    ]


def ensure_demo_book(conn: sqlite3.Connection, demo_key: str) -> tuple[dict, bool]:
    spec = DEMO_BOOKS.get(demo_key)
    if spec is None:
        raise NotFoundError(f"unknown demo book {demo_key!r}; try one of {sorted(DEMO_BOOKS)}")
    existing = conn.execute("SELECT book_id FROM books WHERE book_id = ?", (spec.book_id,)).fetchone()
    if existing is not None:
        return dict(books_service.require_book(conn, spec.book_id)), False
    _BUILDERS[demo_key](conn, datetime.now(timezone.utc))
    return dict(books_service.require_book(conn, spec.book_id)), True


def seed_if_empty(conn: sqlite3.Connection) -> bool:
    if conn.execute("SELECT COUNT(*) AS n FROM books").fetchone()["n"] > 0:
        return False
    now = datetime.now(timezone.utc)
    for builder in _BUILDERS.values():
        builder(conn, now)
    return True


def seed_default_database() -> bool:
    with connection() as conn:
        return seed_if_empty(conn)
