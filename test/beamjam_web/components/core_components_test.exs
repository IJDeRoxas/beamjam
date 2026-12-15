defmodule BeamjamWeb.CoreComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest
  import BeamjamWeb.CoreComponents

  describe "flash/1" do
    test "attaches the fully qualified auto-hide hook" do
      html = render_component(&flash/1, flash: %{"info" => "hello"}, kind: :info)

      assert html =~ ~s(phx-hook="BeamjamWeb.CoreComponents.FlashAutoHide")
    end

    test "does not attach the hook when auto_hide is false" do
      html =
        render_component(&flash/1,
          flash: %{"error" => "boom"},
          kind: :error,
          auto_hide: false
        )

      refute html =~ "phx-hook"
    end
  end
end
