import pytest
from hypothesis import given
from hypothesis import strategies as st

from {{crate_name}}_core import greeting


@pytest.mark.parametrize(
    ("name", "expected"),
    [
        ("Ada", "Hello, Ada!"),
        ("  Ada \n", "Hello, Ada!"),
        ("", "Hello, world!"),
        ("   ", "Hello, world!"),
    ],
)
def test_greeting(name: str, expected: str) -> None:
    assert greeting(name) == expected


@given(st.text())
def test_greeting_ignores_surrounding_whitespace(name: str) -> None:
    assert greeting(f" \t{name}\n ") == greeting(name)


@given(st.text().filter(str.strip))
def test_greeting_names_whoever_is_named(name: str) -> None:
    assert greeting(name) == f"Hello, {name.strip()}!"
