defmodule MogrifyTest do
  use Mogrify.Options
  use ExUnit.Case, async: false

  import Mogrify
  import ExUnit.CaptureIO, only: [capture_io: 1]

  alias Mogrify.Image

  @fixture Path.join(__DIR__, "fixtures/bender.jpg")
  @fixture_with_space Path.join(__DIR__, "fixtures/image with space in name/ben der.jpg")
  @fixture_animated Path.join(__DIR__, "fixtures/bender_anim.gif")
  @fixture_rgbw Path.join(__DIR__, "fixtures/rgbw.png")
  @fixture_rgbwa Path.join(__DIR__, "fixtures/rgbwa.png")
  @temp_directory "#{System.tmp_dir()}/mogrify" |> Path.expand()
  @temp_test_directory "#{System.tmp_dir()}/mogrify test folder" |> Path.expand()
  @temp_image_with_space Path.join(@temp_test_directory, "1 1.jpg")

  # Use this method to compare decoded pixels instead of PNG bytes.
  # PNG bytes embed the time of writing, which breaks equality checks when timestamps differ.
  defp pixel_signature(buffer) do
    path = Path.join(System.tmp_dir(), "mogrify_signature_#{System.unique_integer([:positive])}.png")
    File.write!(path, buffer)
    signature = identify(path, format: "%#")
    File.rm!(path)
    signature
  end

  # Hides a value's type from the compiler's type checker, which otherwise
  # warns about calls that are meant to raise.
  defp untyped(value), do: Process.get(make_ref(), value)

  test ".open" do
    image = open("./test/fixtures/bender.jpg")
    assert %Image{path: @fixture, ext: ".jpg"} = image

    image = open(@fixture)
    assert %Image{path: @fixture, ext: ".jpg"} = image
  end

  test ".open when file name has spaces" do
    image = open("./test/fixtures/image with space in name/ben der.jpg")
    assert %Image{path: @fixture_with_space, ext: ".jpg"} = image

    image = open(@fixture_with_space)
    assert %Image{path: @fixture_with_space, ext: ".jpg"} = image
  end

  test ".open when file does not exist" do
    assert_raise File.Error, fn ->
      open("./test/fixtures/does_not_exist.jpg")
    end
  end

  test ".save" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    image = open(@fixture) |> save(path: path)

    assert File.regular?(path) == true
    assert %Image{path: ^path} = image
    File.rm!(path)
  end

  test ".save when file name has spaces" do
    File.mkdir_p!(@temp_test_directory)

    image = open(@fixture) |> save(path: @temp_image_with_space)

    assert File.regular?(@temp_image_with_space) == true
    assert %Image{path: @temp_image_with_space} = image

    File.rm_rf!(@temp_test_directory)
  end

  test ".save in place" do
    # setup, make a copy
    path = Path.join(@temp_directory, "1.jpg")
    open(@fixture) |> save(path: path)

    # test begins
    image = open(path) |> resize("600x600") |> save(in_place: true) |> verbose
    assert %Image{path: ^path, height: 584, width: 600} = image

    File.rm!(path)
  end

  test ".save in place when file name has spaces" do
    # setup, make a copy
    File.mkdir_p!(@temp_test_directory)
    open(@fixture) |> save(path: @temp_image_with_space)

    # test begins
    image = open(@temp_image_with_space) |> resize("600x600") |> save(in_place: true) |> verbose
    assert %Image{path: @temp_image_with_space, height: 584, width: 600} = image

    File.rm_rf!(@temp_test_directory)
  end

  test ".save :in_place ignores :path option" do
    # setup, make a copy
    path = Path.join(@temp_directory, "1.jpg")
    open(@fixture) |> save(path: path)

    # test begins
    image =
      open(path) |> resize("600x600") |> save(in_place: true, path: "#{path}-ignore") |> verbose

    assert %Image{path: ^path, height: 584, width: 600} = image

    File.rm!(path)
  end

  test ".save :in_place ignores :path option when file name has spaces" do
    # setup, make a copy
    File.mkdir_p!(@temp_test_directory)
    open(@fixture) |> save(path: @temp_image_with_space)

    # test begins
    image =
      open(@temp_image_with_space)
      |> resize("600x600")
      |> save(in_place: true, path: "#{@temp_image_with_space}-ignore")
      |> verbose

    assert %Image{path: @temp_image_with_space, height: 584, width: 600} = image

    File.rm_rf!(@temp_test_directory)
  end

  test "save should create directory if it doesn't exist" do
    path_to_delete = Path.join(System.tmp_dir(), "/folder-doesnt-exist1/")
    path = path_to_delete <> "/folder-doesnt-exist2/folder-doesnt-exist3/1.jpg"

    image = open(@fixture) |> save(path: path)

    assert File.regular?(path)
    assert %Image{path: ^path} = image
    File.rm_rf!(path_to_delete)
  end

  test ".create" do
    path = Path.join(System.tmp_dir(), "1.jpg")
    image = %Image{} |> canvas("white") |> create(path: path)

    assert File.exists?(path) == true
    assert %Image{path: ^path} = image

    File.rm!(path)
  end

  test ".create when file name has spaces" do
    File.mkdir_p!(@temp_test_directory)

    image =
      %Image{}
      |> canvas("white")
      |> create(path: @temp_image_with_space)

    assert File.exists?(@temp_image_with_space) == true
    assert %Image{path: @temp_image_with_space} = image

    File.rm_rf!(@temp_test_directory)
  end

  test ".create without :path writes to the temporary path it returns" do
    name = "mogrify_create_#{System.unique_integer([:positive])}.png"
    stray_path = Path.join(System.tmp_dir(), name)

    image = %Image{path: name, ext: ".png"} |> canvas("white") |> create()

    on_exit(fn ->
      File.rm(image.path)
      File.rm(stray_path)
    end)

    assert image.path != stray_path
    assert File.regular?(image.path)
    refute File.exists?(stray_path)
  end

  describe ".create on an image that has a path of its own" do
    setup do
      dir = Path.join(System.tmp_dir(), "mogrify-create-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, dir: dir, image: %Image{path: "own.png", ext: ".png"} |> canvas("white")}
    end

    test "writes to the :path it is given", %{dir: dir, image: image} do
      path = Path.join(dir, "given.jpg")

      assert %Image{path: ^path, ext: ".jpg"} = create(image, path: path)
      assert File.regular?(path)
      assert File.ls!(dir) == ["given.jpg"]
    end

    test "keeps its file name when :path is a directory", %{dir: dir, image: image} do
      path = Path.join(dir, "own.png")

      assert %Image{path: ^path, ext: ".png"} = create(image, path: dir)
      assert File.regular?(path)
    end

    test "keeps its file name when :path ends in a slash", %{dir: dir, image: image} do
      path = Path.join([dir, "new", "own.png"])

      assert %Image{path: ^path, ext: ".png"} = create(image, path: Path.join(dir, "new") <> "/")
      assert File.regular?(path)
    end
  end

  test "create should create directory if it doesn't exist" do
    path_to_delete = Path.join(System.tmp_dir(), "/folder-doesnt-exist1-b/")
    path = path_to_delete <> "/folder-doesnt-exist2/folder-doesnt-exist3/1.jpg"

    image = %Image{} |> canvas("white") |> create(path: path)

    assert File.regular?(path)
    assert %Image{path: ^path} = image
    File.rm_rf!(path_to_delete)
  end

  test ".canvas with a color that has spaces" do
    path1 = Path.join(System.tmp_dir(), "1canvas.png")
    path2 = Path.join(System.tmp_dir(), "2canvas.png")

    image1 = %Image{} |> custom("size", "2x2") |> canvas("rgb(255, 0, 0)") |> create(path: path1)
    image2 = %Image{} |> custom("size", "2x2") |> canvas("red") |> create(path: path2)

    assert identify(image1.path, format: "%#") == identify(image2.path, format: "%#")

    File.rm!(path1)
    File.rm!(path2)
  end

  @tag :plasma
  test "plasma success" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    image =
      %Image{}
      |> custom("plasma", "fractal")
      |> create(path: path)

    assert File.exists?(path) == true
    assert %Image{path: ^path} = image

    File.rm!(path)
  end

  @tag :plasma
  test "plasma binary output buffer matches file output" do
    image =
      %Image{}
      |> custom("seed", 10)
      |> custom("plasma", "fractal")

    result1 = image |> custom("stdout", "png:-") |> create(buffer: true)
    result2 = image |> create(path: Path.join(System.tmp_dir(), "1.png"))
    assert pixel_signature(result1.buffer) == identify(result2.path, format: "%#")
  end

  @tag :plasma
  test "plasma seed is used" do
    image_seed10 =
      %Image{}
      |> custom("seed", 10)
      |> custom("plasma", "fractal")

    image_seed20 =
      %Image{}
      |> custom("seed", 20)
      |> custom("plasma", "fractal")

    result_seed10_1 = image_seed10 |> custom("stdout", "png:-") |> create(buffer: true)
    result_seed10_2 = image_seed10 |> custom("stdout", "png:-") |> create(buffer: true)
    result_seed20 = image_seed20 |> custom("stdout", "png:-") |> create(buffer: true)

    assert pixel_signature(result_seed10_1.buffer) == pixel_signature(result_seed10_2.buffer)
    assert pixel_signature(result_seed10_1.buffer) != pixel_signature(result_seed20.buffer)
  end

  @tag :pango
  test "pango success" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    image =
      %Image{}
      |> custom("pango", ~S(<span foreground="yellow">hello test</span>))
      |> create(path: path)

    assert File.exists?(path) == true
    assert %Image{path: ^path} = image

    File.rm!(path)
  end

  @tag :pango
  test "pango by using single quotes" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    image =
      %Image{}
      |> custom("pango", ~S('<span foreground="yellow">hello test</span>'))
      |> create(path: path)

    assert File.exists?(path) == true
    assert %Image{path: ^path} = image

    File.rm!(path)
  end

  @tag :pango
  test "pango by wrapping in <markup /> tags" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    image =
      %Image{}
      |> custom("pango", ~S(<markup><span foreground="yellow">hello test</span></markup>'))
      |> create(path: path)

    assert File.exists?(path) == true
    assert %Image{path: ^path} = image

    File.rm!(path)
  end

  @tag :pango
  test "pango with invalid markup" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    # pango command should return nonzero exit status on invalid markup
    assert_raise MatchError, fn ->
      %Image{}
      |> custom("pango", ~S(<span foreground="yellow">hello test))
      |> create(path: path)
    end

    assert File.exists?(path) == false
  end

  @tag :pango
  test "binary output" do
    image =
      %Image{}
      |> custom("pango", ~S(<span foreground="yellow">hello test</span>))
      |> custom("stdout", "png:-")
      |> create(buffer: true)

    assert is_binary(image.buffer)
  end

  @tag :pango
  test "binary output using into: IO.stream/2" do
    stdout =
      capture_io(fn ->
        image =
          %Image{}
          |> custom("pango", ~S(<span foreground="yellow">hello test</span>))
          |> custom("stdout", "png:-")
          |> create(buffer: true, into: IO.binstream(:stdio, :line))

        assert %IO.Stream{} = image.buffer
      end)

    assert is_binary(stdout)
  end

  @tag :pango
  test "binary output buffer matches file output" do
    image =
      %Image{}
      |> custom("pango", ~S(<span foreground="yellow">hello test</span>))

    result1 = image |> custom("stdout", "png:-") |> create(buffer: true)
    result2 = image |> create(path: Path.join(System.tmp_dir(), "1.png"))

    assert pixel_signature(result1.buffer) == identify(result2.path, format: "%#")
  end

  test ".copy" do
    image = open(@fixture) |> copy
    tmp_dir = System.tmp_dir() |> Regex.escape()
    slash = if String.ends_with?(tmp_dir, "/"), do: "", else: "/"
    assert Regex.match?(~r(#{tmp_dir}#{slash}\d+-bender\.jpg), image.path)
  end

  test ".copy when file name has spaces" do
    image = open(@fixture_with_space) |> copy
    tmp_dir = System.tmp_dir() |> Regex.escape()
    slash = if String.ends_with?(tmp_dir, "/"), do: "", else: "/"
    assert Regex.match?(~r(#{tmp_dir}#{slash}\d+-ben\sder\.jpg), image.path)
  end

  test ".temporary_path_for does not repeat a path" do
    image = open(@fixture)
    paths = for _ <- 1..5000, do: temporary_path_for(image)

    assert length(Enum.uniq(paths)) == 5000
  end

  test ".temporary_path_for keeps a short file name" do
    name = %Image{path: "/somewhere/bender.jpg"} |> temporary_path_for() |> Path.basename()

    assert Regex.match?(~r/^\d+-bender\.jpg$/, name)
  end

  test ".temporary_path_for shortens a file name that would pass 255 bytes" do
    long_name = String.duplicate("a", 236) <> ".jpg"
    name = %Image{path: "/somewhere/" <> long_name} |> temporary_path_for() |> Path.basename()

    assert byte_size(name) <= 255
    assert Regex.match?(~r/^\d+-a+\.jpg$/, name)
  end

  test ".temporary_path_for shortens a multi-byte file name on a character boundary" do
    long_name = String.duplicate("é", 120) <> ".jpg"
    name = %Image{path: "/somewhere/" <> long_name} |> temporary_path_for() |> Path.basename()

    assert byte_size(name) <= 255
    assert String.valid?(name)
    assert Regex.match?(~r/^\d+-é+\.jpg$/u, name)
  end

  test ".temporary_path_for shortens a file name whose extension is too long to keep" do
    long_name = "a." <> String.duplicate("b", 300)
    name = %Image{path: "/somewhere/" <> long_name} |> temporary_path_for() |> Path.basename()

    assert byte_size(name) <= 255
    assert Regex.match?(~r/^\d+-a\.b+$/, name)
  end

  test ".verbose" do
    image = open(@fixture)
    assert %Image{format: "jpeg", height: 292, width: 300, animated: false} = verbose(image)
  end

  test ".verbose when file name has spaces" do
    image = open(@fixture_with_space)
    assert %Image{format: "jpeg", height: 292, width: 300, animated: false} = verbose(image)
  end

  test ".verbose animated" do
    image = open(@fixture_animated)
    assert %Image{format: "gif", animated: true} = verbose(image)
  end

  test ".verbose should not change file modification time" do
    %{mtime: old_time} = File.stat!(@fixture)

    :timer.sleep(1000)
    open(@fixture) |> verbose

    %{mtime: new_time} = File.stat!(@fixture)
    assert old_time == new_time
  end

  test ".verbose frame_count" do
    assert %Image{frame_count: 1} = open(@fixture) |> verbose
    assert %Image{frame_count: 2} = open(@fixture_animated) |> verbose
  end

  test ".identify" do
    assert %{format: "jpeg", height: 292, width: 300, animated: false} = identify(@fixture)
  end

  test ".identify with format" do
    assert "Undefined" = identify(@fixture, format: "'%[orientation]'")
  end

  test ".format" do
    image = open(@fixture) |> format("png") |> save |> verbose
    assert %Image{ext: ".png", format: "png", height: 292, width: 300} = image
  end

  test ".format updates format after save" do
    image = open(@fixture) |> format("png") |> save
    assert %Image{ext: ".png", format: "png"} = image
  end

  test ".format updates format, ext, and path after save in place" do
    # setup, make a copy
    path = Path.join(@temp_directory, "1.jpg")
    open(@fixture) |> save(path: path)

    image = open(path) |> format("png") |> save(in_place: true)

    expected_path = Path.join(@temp_directory, "1.png")
    assert %Image{ext: ".png", format: "png", path: ^expected_path} = image
  end

  test ".format when output path has no extension" do
    orig = open(@fixture) |> verbose
    assert "jpeg" == orig.format

    path = Path.join(System.tmp_dir(), "mogrify_test_no_ext")

    orig
    |> format("png")
    |> save(path: path)

    image =
      open(path)
      |> verbose

    assert "png" == image.format
  end

  test ".resize" do
    image = open(@fixture) |> resize("100x100") |> save |> verbose
    assert %Image{width: 100, height: 97} = image
  end

  test ".resize_to_fill" do
    image = open(@fixture) |> resize_to_fill("450x300") |> save |> verbose
    assert %Image{width: 450, height: 300} = image
  end

  test ".resize_to_limit" do
    image = open(@fixture) |> resize_to_limit("200x200") |> save |> verbose
    assert %Image{width: 200, height: 195} = image
  end

  test ".extent" do
    image = open(@fixture) |> extent("500x500") |> save |> verbose
    assert %Image{width: 500, height: 500} = image
  end

  test ".custom with plus-form of a command" do
    image_minus = open(@fixture) |> custom("raise", 50) |> save |> verbose
    image_plus = open(@fixture) |> custom("+raise", 50) |> save |> verbose
    %{size: size_minus} = File.stat!(image_minus.path)
    %{size: size_plus} = File.stat!(image_plus.path)
    assert size_minus != size_plus
  end

  test ".custom with explicit minus-form of a command" do
    image_implicit = open(@fixture) |> custom("raise", 50) |> save |> verbose
    image_explicit = open(@fixture) |> custom("-raise", 50) |> save |> verbose
    %{size: size_implicit} = File.stat!(image_implicit.path)
    %{size: size_explicit} = File.stat!(image_explicit.path)
    assert size_implicit == size_explicit
  end

  test ".custom annotate with multiple words" do
    path1 = Path.join(System.tmp_dir(), "1annotate.jpg")
    path2 = Path.join(System.tmp_dir(), "2annotate.jpg")

    image1 =
      open(@fixture)
      |> custom("annotate", "90 testing")
      |> save(path: path1)

    image2 =
      open(@fixture)
      |> custom("annotate", "90 testing multiple words")
      |> save(path: path2)

    assert identify(image1.path, format: "%#") != identify(image2.path, format: "%#")

    File.rm!(path1)
    File.rm!(path2)
  end

  test ".limit" do
    path = Path.join(System.tmp_dir(), "1limit.jpg")
    on_exit(fn -> File.rm(path) end)

    open(@fixture) |> limit("memory 64MiB") |> save(path: path)
    assert File.regular?(path)
    File.rm!(path)

    open(@fixture) |> limit(:memory, "64MiB") |> save(path: path)
    assert File.regular?(path)
  end

  test ".limit/3 with a value that has a space" do
    path = Path.join(System.tmp_dir(), "1limit.jpg")
    on_exit(fn -> File.rm(path) end)

    open(@fixture) |> limit(:memory, "64 MiB") |> save(path: path)
    assert File.regular?(path)
  end

  test ".limit applies before save reads the image" do
    path = Path.join(System.tmp_dir(), "2limit.jpg")
    on_exit(fn -> File.rm(path) end)

    assert_raise MatchError, fn -> open(@fixture) |> limit(:width, 10) |> save(path: path) end
    assert_raise MatchError, fn -> open(@fixture) |> limit("width 10") |> save(path: path) end
    assert_raise MatchError, fn -> open(@fixture) |> resize("5x5") |> limit(:width, 10) |> save(path: path) end
  end

  test ".custom morphology succeeds" do
    path = Path.join(System.tmp_dir(), "1.jpg")

    open(@fixture)
    |> custom("morphology", "TopHat Disk")
    |> save(path: path)

    File.rm!(path)
  end

  test ".histogram with no transparency" do
    hist = open(@fixture_rgbw) |> histogram |> Enum.sort_by(fn %{"hex" => hex} -> hex end)

    expected = [
      %{
        "alpha" => 255,
        "blue" => 255,
        "count" => 400,
        "green" => 0,
        "hex" => "#0000FF",
        "red" => 0
      },
      %{
        "alpha" => 255,
        "blue" => 0,
        "count" => 225,
        "green" => 255,
        "hex" => "#00FF00",
        "red" => 0
      },
      %{
        "alpha" => 255,
        "blue" => 0,
        "count" => 525,
        "green" => 0,
        "hex" => "#FF0000",
        "red" => 255
      },
      %{
        "alpha" => 255,
        "blue" => 255,
        "count" => 1350,
        "green" => 255,
        "hex" => "#FFFFFF",
        "red" => 255
      }
    ]

    assert hist == expected
  end

  test ".histogram with transparency" do
    hist = open(@fixture_rgbwa) |> histogram |> Enum.sort_by(fn %{"hex" => hex} -> hex end)

    expected = [
      %{
        "alpha" => 189,
        "blue" => 255,
        "count" => 400,
        "green" => 0,
        "hex" => "#0000FFBD",
        "red" => 0
      },
      %{
        "alpha" => 189,
        "blue" => 0,
        "count" => 225,
        "green" => 255,
        "hex" => "#00FF00BD",
        "red" => 0
      },
      %{
        "alpha" => 189,
        "blue" => 0,
        "count" => 525,
        "green" => 0,
        "hex" => "#FF0000BD",
        "red" => 255
      },
      %{
        "alpha" => 189,
        "blue" => 255,
        "count" => 1350,
        "green" => 255,
        "hex" => "#FFFFFFBD",
        "red" => 255
      }
    ]

    assert hist == expected
  end

  test ".histogram with fractional rgb values succeeds" do
    hist =
      open(@fixture)
      |> custom("-alpha", "remove")
      |> custom("-colors", 8)
      |> histogram()

    assert is_list(hist) and length(hist) > 0
  end

  # Skipped because RGB values and counts differ by system and ImageMagick version
  @tag :skip
  test ".histogram with fractional rgb values" do
    hist =
      open(@fixture)
      |> custom("-alpha", "remove")
      |> custom("-colors", 8)
      |> histogram()

    expected = [
      %{"alpha" => 255, "blue" => 34, "count" => 1976, "green" => 33, "hex" => "#202122", "red" => 32},
      %{"alpha" => 255, "blue" => 64, "count" => 2424, "green" => 63, "hex" => "#3E3F40", "red" => 62},
      %{"alpha" => 255, "blue" => 103, "count" => 4669, "green" => 101, "hex" => "#656567", "red" => 101},
      %{"alpha" => 255, "blue" => 127, "count" => 1319, "green" => 128, "hex" => "#7D807F", "red" => 125},
      %{"alpha" => 255, "blue" => 129, "count" => 4915, "green" => 129, "hex" => "#7F8181", "red" => 127},
      %{"alpha" => 255, "blue" => 150, "count" => 5913, "green" => 148, "hex" => "#939496", "red" => 147},
      %{"alpha" => 255, "blue" => 191, "count" => 8142, "green" => 192, "hex" => "#BDC0BF", "red" => 189},
      %{"alpha" => 255, "blue" => 244, "count" => 58242, "green" => 245, "hex" => "#F4F5F4", "red" => 244}
    ]

    assert hist == expected
  end

  test "allows to pass options to command throw add_option" do
    rotate_image = open(@fixture) |> add_option(option_rotate("-90>"))

    assert rotate_image.operations == [{"-rotate", "-90>"}]
  end

  test "raise ArgumentError when no argument is passed to option when is required " do
    assert_raise ArgumentError,
                 "the option rotate need arguments. Be sure to pass arguments to option_rotate(arg)",
                 fn ->
                   open(@fixture) |> add_option(untyped(option_rotate()))
                 end
  end

  test "raise ArgumentError when no argument is passed to option when is required and return correct message for options with plus sign" do
    assert_raise ArgumentError,
                 "the option gamma need arguments. Be sure to pass arguments to option_plus_gamma(arg)",
                 fn ->
                   open(@fixture) |> add_option(untyped(option_plus_gamma()))
                 end
  end

  test "raise ArgumentError when no argument is passed to option when is required and return correct message for options name with hyphens in the middle of the name" do
    assert_raise ArgumentError,
                 "the option gaussian_blur need arguments. Be sure to pass arguments to option_gaussian_blur(arg)",
                 fn ->
                   open(@fixture) |> add_option(untyped(option_gaussian_blur()))
                 end
  end

  @tag timeout: 5000
  test ".auto_orient should not hang" do
    open(@fixture) |> auto_orient |> save
  end

  for {sign, word} <- [{"-", "dash"}, {"+", "plus"}] do
    describe "a path that starts with a #{word}" do
      @negate sign <> "negate"
      @flip sign <> "flip"
      @version sign <> "version"
      @out sign <> "out.jpg"
      @in_dir sign <> "dir/1.png"

      setup do
        dir = Path.join(System.tmp_dir(), "mogrify-sign-#{System.unique_integer([:positive])}")
        File.mkdir_p!(dir)
        File.cp!(@fixture, Path.join(dir, @negate))
        File.cp!(@fixture_rgbw, Path.join(dir, @flip))

        cwd = File.cwd!()
        File.cd!(dir)

        on_exit(fn ->
          File.cd!(cwd)
          File.rm_rf!(dir)
        end)
      end

      test "is identified as a file" do
        assert %{format: "jpeg", height: 292, width: 300} = identify(@negate)
        assert "300" = identify(@negate, format: "%w")
        assert %Image{format: "jpeg", width: 300} = verbose(%Image{path: @negate})
      end

      test "raises when there is no such file" do
        assert_raise MatchError, fn -> identify(@version) end
        assert_raise MatchError, fn -> identify(@version, format: "%w") end
      end

      test "is saved from and to" do
        image = %Image{path: @negate, ext: ""} |> save(path: @out)

        assert %Image{path: @out} = image
        assert identify(@out, format: "%#") == open(@fixture) |> save |> Map.fetch!(:path) |> identify(format: "%#")
      end

      test "is saved in place" do
        image = %Image{path: @negate, ext: ""} |> resize("150x150") |> save(in_place: true) |> verbose
        assert %Image{path: @negate, width: 150} = image
      end

      test "is read by histogram" do
        assert histogram(%Image{path: @flip}) == histogram(open(@fixture_rgbw))
      end

      test "is created in a directory that starts with a #{word}" do
        image = %Image{} |> canvas("white") |> create(path: @in_dir)

        assert %Image{path: @in_dir} = image
        assert File.regular?(@in_dir)
      end
    end
  end

  describe "a file name that looks like identify output" do
    setup do
      dir = Path.join(System.tmp_dir(), "mogrify-identify-#{System.unique_integer([:positive])}")
      File.mkdir_p!(dir)
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, dir: dir}
    end

    test "does not change the format and size", %{dir: dir} do
      path = Path.join(dir, "x PNG 1x1 .jpg")
      File.cp!(@fixture, path)

      assert %{format: "jpeg", height: 292, width: 300, animated: false, frame_count: 1} = identify(path)
      assert %Image{format: "jpeg", height: 292, width: 300} = open(path) |> verbose
    end

    test "does not change the frame count", %{dir: dir} do
      path = Path.join(dir, "a[7] GIF 9x9 .gif")
      File.cp!(@fixture_animated, path)

      assert %{format: "gif", animated: true, frame_count: 2} = identify(path)
    end
  end
end
