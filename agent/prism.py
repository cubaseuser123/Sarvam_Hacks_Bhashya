import logging

import httpx

PRISM_URL = "https://api.sarvam.ai/v2/systemone"
PRISM_MODEL = "sarvam-prism"
SHORTCUT_THRESHOLD = 0.80
NOISE_THRESHOLD = 0.40

INTENT_CRITERIA = {
    "continue": "resume or continue reading the book (e.g. continue, aage padho, chalo, go on)",
    "pause": "pause or stop reading (e.g. pause, ruko, stop, hold on)",
    "repeat": "repeat the last sentence or read it again (e.g. repeat, phir se padho, dobara bolo)",
    "skip": "skip the current sentence, diagram, or section (e.g. skip, aage badho, next)",
    "walkthrough_diagram": "walk through the diagram step by step (e.g. walkthrough, diagram step by step samjhao)",
    "walkthrough_code": "walk through the code block step by step (e.g. code breakdown, explain the code step by step, walk me through the code)",
    "read_literal_code": "read the raw literal code line by line (e.g. read literal code, exact code padho)",
    "read_citation": "read the citation or reference (e.g. read citation, reference padho)",
    "toggle_busy_mode": "switch busy mode on or off (e.g. busy mode on, turn off busy mode, busy mode chalu karo)",
    "speed_up": "read faster or increase speed without naming a specific number (e.g. go faster, thoda tez padho, speed up)",
    "slow_down": "read slower or decrease speed without naming a specific number (e.g. slow down, decrease speed, reduce speed, slower, dheere padho, thoda slow karo)",
    "needs_llm": (
        "a question about the book, asking for an explanation or analogy, "
        "language or translation requests, going back to a previous passage, "
        "jumping to the main section or a named section, "
        "setting a specific numeric speed like 2x or 0.75x, "
        "saving a passage, web search, recall quiz, "
        "or a multi-intent utterance combining two actions"
    ),
}

MASTERY_CRITERIA = [
    "revisit: wrong, blank, or completely confused",
    "shaky: partially correct, incomplete, or vague",
    "solid: accurate, clear explanation of the core idea",
]
MASTERY_LABELS = ("revisit", "shaky", "solid")

logger = logging.getLogger(__name__)


def parse_routing_response(
    data,
    threshold=SHORTCUT_THRESHOLD,
    noise_threshold=NOISE_THRESHOLD,
):
    answers = (data or {}).get("answers") or {}
    real_ans = answers.get("is_real_interruption") or {}
    is_real_prob = float(real_ans.get("noul", 1.0))
    if is_real_prob < noise_threshold:
        return {
            "action": "ignore_noise",
            "is_real_prob": is_real_prob,
            "intent": None,
            "intent_prob": 0.0,
        }

    intent_ans = answers.get("intent") or {}
    choice = intent_ans.get("choice")
    probs = intent_ans.get("probabilities") or {}
    intent_prob = float(probs.get(choice, 0.0)) if choice else 0.0

    # why: only fire a Tier-1 shortcut when choice confidence clears the 0.80 bar
    if choice and choice != "needs_llm" and intent_prob >= threshold:
        return {
            "action": choice,
            "is_real_prob": is_real_prob,
            "intent": choice,
            "intent_prob": intent_prob,
        }

    return {
        "action": "needs_llm",
        "is_real_prob": is_real_prob,
        "intent": choice,
        "intent_prob": intent_prob,
    }


def parse_mastery_response(data):
    answers = (data or {}).get("answers") or {}
    mastery_ans = answers.get("mastery") or {}
    probs = mastery_ans.get("probabilities") or {}
    if not probs:
        return "shaky"

    best_idx = 1
    best_prob = -1.0
    for idx in range(len(MASTERY_LABELS)):
        prob = float(probs.get(str(idx), 0.0))
        if prob > best_prob:
            best_prob = prob
            best_idx = idx
    return MASTERY_LABELS[best_idx]


async def _post_systemone(api_key, payload, http_client=None, timeout=3.0):
    headers = {"api-subscription-key": api_key}
    if http_client is not None and not http_client.is_closed:
        return await http_client.post(PRISM_URL, headers=headers, json=payload, timeout=timeout)
    async with httpx.AsyncClient(timeout=timeout) as client:
        return await client.post(PRISM_URL, headers=headers, json=payload)


async def classify_utterance(
    api_key,
    text,
    state="NARRATING_PROSE",
    has_diagram=False,
    has_code=False,
    http_client=None,
    timeout=3.0,
):
    if not api_key or not (text or "").strip():
        return {"action": "needs_llm", "is_real_prob": 1.0, "intent": None, "intent_prob": 0.0}

    state_text = (
        "Playback state: "
        + str(state)
        + "\nHas active diagram: "
        + ("yes" if has_diagram else "no")
        + "\nHas active code block: "
        + ("yes" if has_code else "no")
        + "\nListener utterance: "
        + text.strip()
    )
    payload = {
        "model": PRISM_MODEL,
        "state": state_text,
        "questions": {
            "is_real_interruption": {
                "type": "noul",
                "instructions": (
                    "Is this a real command or question rather than a cough, noise, "
                    "or passive filler/backchannel like hmm, uh-huh, or acha?"
                ),
            },
            "intent": {
                "type": "choice",
                "instructions": (
                    "Pick the matching single listening command, or needs_llm if it is "
                    "a question, save request, recall request, or multi-intent request."
                ),
                "criteria": INTENT_CRITERIA,
            },
        },
    }
    try:
        resp = await _post_systemone(api_key, payload, http_client=http_client, timeout=timeout)
        if resp.status_code != 200:
            logger.warning("sarvam-prism HTTP %s: %s", resp.status_code, resp.text[:200])
            return {
                "action": "needs_llm",
                "is_real_prob": 1.0,
                "intent": None,
                "intent_prob": 0.0,
                "error": "HTTP " + str(resp.status_code),
            }
        return parse_routing_response(resp.json())
    except Exception as exc:
        logger.warning("sarvam-prism classification failed: %s", exc)
        return {
            "action": "needs_llm",
            "is_real_prob": 1.0,
            "intent": None,
            "intent_prob": 0.0,
            "error": str(exc),
        }


async def grade_recall_answer(
    api_key,
    prompt,
    user_answer,
    assistant_reply="",
    http_client=None,
    timeout=5.0,
):
    if not api_key or not (user_answer or "").strip():
        return "shaky"

    state_text = (
        "Prompt: "
        + str(prompt or "")
        + "\nListener answer: "
        + user_answer.strip()
        + "\nTutor reply: "
        + str(assistant_reply or "")
    )
    payload = {
        "model": PRISM_MODEL,
        "state": state_text,
        "questions": {
            "mastery": {
                "type": "score",
                "instructions": "Grade how accurately the listener explained the concept in the prompt.",
                "criteria": MASTERY_CRITERIA,
            }
        },
    }
    try:
        resp = await _post_systemone(api_key, payload, http_client=http_client, timeout=timeout)
        if resp.status_code != 200:
            logger.warning("sarvam-prism grading HTTP %s", resp.status_code)
            return "shaky"
        return parse_mastery_response(resp.json())
    except Exception as exc:
        logger.warning("sarvam-prism grading failed: %s", exc)
        return "shaky"
