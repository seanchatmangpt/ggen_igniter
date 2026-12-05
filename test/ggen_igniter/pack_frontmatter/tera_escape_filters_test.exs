defmodule GgenIgniter.PackFrontmatter.TeraEscapeFiltersTest do
  @moduledoc "Chicago-style: real `Tera.render/2` over real templates; state-based assertions."
  use ExUnit.Case, async: true

  alias GgenIgniter.PackFrontmatter.Tera

  describe "ttl_escape filter" do
    test "escapes quote, backslash, newline, carriage return and tab" do
      env = %{"v" => "a\"b\\c\nd\re\tf"}
      assert Tera.render("\"{{ v | ttl_escape }}\"", env) == "\"a\\\"b\\\\c\\nd\\re\\tf\""
    end

    test "nil renders as the empty string" do
      assert Tera.render("[{{ v | ttl_escape }}]", %{"v" => nil}) == "[]"
    end
  end

  describe "sort and unique filters" do
    test "sort then unique on a list" do
      env = %{"xs" => ["b", "a", "b", "c", "a"]}

      tpl =
        "{% for x in xs | sort | unique %}{{ x }}{% if not loop.last %},{% endif %}{% endfor %}"

      assert Tera.render(tpl, env) == "a,b,c"
    end

    test "unique preserves first-seen order without sort" do
      env = %{"xs" => ["b", "a", "b"]}
      assert Tera.render("{{ xs | unique | join(sep=\",\") }}", env) == "b,a"
    end
  end
end
