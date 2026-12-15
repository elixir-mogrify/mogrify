defmodule Mogrify do
  alias Mogrify.Image
  alias Mogrify.Option

  @doc """
  Opens image source.
  """
  def open(path) do
    path = Path.expand(path)
    if not File.regular?(path), do: raise(File.Error)

    %Image{path: path, ext: Path.extname(path)}
  end

  @doc """
  Saves modified image.

  ## Options

  * `:path` - The output path of the image. Defaults to a temporary file.
  * `:in_place` - Overwrite the original image, ignoring `:path` option. Default `false`.
  """
  def save(image, opts \\ []) do
    cmd_opts = [stderr_to_stdout: true]

    if opts[:in_place] do
      final_output_path = if image.dirty[:path], do: image.dirty[:path], else: image.path

      args = arguments_for_saving_in_place(image)
      {_, 0} = cmd_mogrify(args, cmd_opts)

      image_after_command(image, final_output_path)
    else
      cmd_output_path = output_path_for(image, opts)
      final_output_path = Keyword.get(opts, :path, cmd_output_path)
      create_folder_if_doesnt_exist!(cmd_output_path)
      create_folder_if_doesnt_exist!(final_output_path)

      args = arguments_for_saving(image, cmd_output_path)
      {_, 0} = cmd_convert(args, cmd_opts)

      # final output path may differ if temporary path was used for image format
      if cmd_output_path != final_output_path do
        # copy then rm, because File.rename/2 may fail across filesystem boundary
        File.copy!(cmd_output_path, final_output_path)
        File.rm!(cmd_output_path)
      end

      image_after_command(image, final_output_path)
    end
  end

  @doc """
  Creates an image from image operators, such as `canvas/2` or `custom(image, "pango", markup)`.

  Runs `convert` with the image's operations and an output path only. The file at the image's
  own path is never read, so `create/2` cannot change an image from `open/1`.
  When using `open/1`, you must use `save/2` instead of `create/2`.

  ## Options

  * `:path` - The output path of the image. Defaults to a temporary file. If a directory is passed in,
    the file goes in that directory under the file name of the image's own path.
  * `:in_place` - Overwrite the original image, ignoring `:path` option. Default `false`.
  * `:buffer` - Pass `true` to write to Collectable in Image.buffer instead of file.
  * `:into` - Used with `:buffer` to specify a Collectable. Defaults to `""`. See `System.cmd/3`.
  """
  def create(image, opts \\ []) do
    if opts[:buffer] do
      cmd_opts = [stderr_to_stdout: false]
      cmd_opts = if opts[:into], do: cmd_opts ++ [into: opts[:into]], else: cmd_opts
      {image_collectable, 0} = cmd_convert(arguments(image), cmd_opts)
      image_after_buffer_command(image, image_collectable)
    else
      cmd_opts = [stderr_to_stdout: true]
      output_path = image |> output_path_for(opts) |> file_in_directory(image)
      create_folder_if_doesnt_exist!(output_path)

      {_, 0} = cmd_convert(arguments_for_creating(image, output_path), cmd_opts)
      image_after_command(image, output_path)
    end
  end

  @doc """
  Returns the histogram of the image

  Runs ImageMagick's `histogram:info:-` command.

  Results are returned as a list of maps where each map includes keys red,
  blue, green, hex and count.

  ## Examples

      iex> open("test/fixtures/rbgw.png") |> histogram
      [
        %{"alpha" => 255, "blue" => 255, "count" => 400, "green" => 0, "hex" => "#0000ff", "red" => 0},
        %{"alpha" => 255, "blue" => 0, "count" => 225, "green" => 255, "hex" => "#00ff00", "red" => 0},
        %{"alpha" => 255, "blue" => 0, "count" => 525, "green" => 0, "hex" => "#ff0000", "red" => 255},
        %{"alpha" => 255, "blue" => 255, "count" => 1350, "green" => 255, "hex" => "#ffffff", "red" => 255}
      ]

  """
  def histogram(image) do
    img = image |> custom("format", "%c")
    args = arguments(img) ++ [path_argument(image.path), "histogram:info:-"]

    res = cmd_convert(args, stderr_to_stdout: false)

    res
    |> elem(0)
    |> process_histogram_output
  end

  defp image_after_command(image, output_path) do
    format = Map.get(image.dirty, :format, image.format)

    %{
      clear_operations(image)
      | path: output_path,
        ext: Path.extname(output_path),
        format: format
    }
  end

  defp image_after_buffer_command(image, image_collectable) do
    %{
      clear_operations(image)
      | buffer: image_collectable
    }
  end

  defp clear_operations(image) do
    %{image | operations: [], dirty: %{}}
  end

  defp cleanse_histogram(hist) do
    hist
    |> Enum.into(%{}, &clean_histogram_entry/1)
  end

  defp clean_histogram_entry({"hex", v}), do: {"hex", v}
  defp clean_histogram_entry({"alpha", ""}), do: {"alpha", 255}
  defp clean_histogram_entry({k, ""}), do: {k, 0}
  defp clean_histogram_entry({k, v}), do: {k, v |> Float.parse() |> elem(0) |> Float.round(0) |> trunc}

  def extract_histogram_data(entry) do
    ~r/^\s+(?<count>\d+):\s+\((?<red>[\d(?:\.\d+)?)\s]+),(?<green>[\d(?:\.\d+)?)\s]+),(?<blue>[\d(?:\.\d+)?)\s]+)(,(?<alpha>[\d(?:\.\d+)?)\s]+))?\)\s+(?<hex>\#[abcdef\d]{6,8})\s+/i
    |> Regex.named_captures(entry)
    |> Enum.map(fn {k, v} -> {k, v |> String.trim()} end)
    |> cleanse_histogram
  end

  defp process_histogram_output(histogram_output) do
    histogram_output
    |> String.split("\n")
    |> Enum.reject(fn s -> s |> String.length() == 0 end)
    |> Enum.map(&extract_histogram_data/1)
  end

  defp output_path_for(image, save_opts) do
    cond do
      save_opts[:in_place] -> image.path
      # temp file to ensure image format applied
      image.dirty[:path] -> temporary_path_for(image)
      save_opts[:path] -> save_opts[:path]
      true -> temporary_path_for(image)
    end
  end

  # used with `convert`
  defp arguments_for_saving(image, path) do
    # A limit only covers arguments following it, so hoist it ahead of the input image.
    {limits, operations} = Enum.split_with(image.operations, &match?({:limit, _}, &1))

    operation_arguments(limits) ++
      [path_argument(image.path)] ++ operation_arguments(operations) ++ [path_argument(path)]
  end

  # used with `mogrify`
  defp arguments_for_saving_in_place(image) do
    arguments(image) ++ [path_argument(image.path)]
  end

  defp arguments_for_creating(image, path) do
    arguments(image) ++ [path_argument(path)]
  end

  defp file_in_directory(path, %{path: image_path}) when is_binary(image_path) do
    if File.dir?(path) or String.ends_with?(path, "/"),
      do: Path.join(path, Path.basename(image_path)),
      else: path
  end

  defp file_in_directory(path, _image), do: path

  # ImageMagick reads an argument that starts with "-" or "+" as an option, and has no "--" to end the options.
  defp path_argument("-" <> _ = path), do: "./" <> path
  defp path_argument("+" <> _ = path), do: "./" <> path
  defp path_argument(path), do: path

  defp arguments(image), do: operation_arguments(image.operations)

  defp operation_arguments(operations) do
    Enum.flat_map(operations, &normalize_arguments/1)
  end

  defp normalize_arguments({:image_operator, params}), do: String.split(params)

  defp normalize_arguments({"annotate", params}),
    do: ["-annotate"] ++ String.split(params, " ", parts: 2)

  defp normalize_arguments({"morphology", params}), do: ["-morphology"] ++ String.split(params)
  defp normalize_arguments({"histogram:" <> option, nil}), do: ["histogram:#{option}"]
  defp normalize_arguments({"pango", params}), do: ["pango:#{params}"]
  defp normalize_arguments({"stdout", params}), do: ["#{params}"]
  defp normalize_arguments({"plasma", params}), do: ["plasma:#{params}"]
  defp normalize_arguments({"canvas", params}), do: ["canvas:#{params}"]
  defp normalize_arguments({"+" <> option, nil}), do: ["+#{option}"]
  defp normalize_arguments({"-" <> option, nil}), do: ["-#{option}"]
  defp normalize_arguments({option, nil}), do: ["-#{option}"]
  defp normalize_arguments({"+" <> option, params}), do: ["+#{option}", to_string(params)]
  defp normalize_arguments({"-" <> option, params}), do: ["-#{option}", to_string(params)]
  defp normalize_arguments({:limit, {type, value}}), do: ["-limit", to_string(type), to_string(value)]
  defp normalize_arguments({:limit, params}), do: ["-limit"] ++ String.split(params)
  defp normalize_arguments({option, params}), do: ["-#{option}", to_string(params)]

  @doc """
  Makes a copy of original image.
  """
  def copy(image) do
    temp = temporary_path_for(image)
    File.cp!(image.path, temp)
    Map.put(image, :path, temp)
  end

  def temporary_path_for(%{dirty: %{path: dirty_path}} = _image) do
    do_temporary_path_for(dirty_path)
  end

  def temporary_path_for(%{path: path} = _image) do
    do_temporary_path_for(path)
  end

  # The longest file name that most filesystems take.
  @max_file_name_bytes 255

  defp do_temporary_path_for(path) do
    name = if path, do: Path.basename(path), else: :rand.uniform(999_999)
    # Wide enough that concurrent calls on the same file name do not collide.
    random = :crypto.strong_rand_bytes(16) |> :binary.decode_unsigned()
    prefix = "#{random}-"
    name = shorten_file_name("#{name}", @max_file_name_bytes - byte_size(prefix))
    Path.join(System.tmp_dir(), prefix <> name)
  end

  # Keeps the extension, which decides the format that ImageMagick writes.
  defp shorten_file_name(name, max_bytes) when byte_size(name) <= max_bytes, do: name

  defp shorten_file_name(name, max_bytes) do
    ext = Path.extname(name)

    if byte_size(ext) < max_bytes do
      take_bytes(Path.rootname(name, ext), max_bytes - byte_size(ext)) <> ext
    else
      take_bytes(name, max_bytes)
    end
  end

  # Cuts between characters, so that a UTF-8 name stays valid.
  defp take_bytes(string, max_bytes) do
    string
    |> String.graphemes()
    |> Enum.reduce_while("", fn grapheme, taken ->
      if byte_size(taken) + byte_size(grapheme) <= max_bytes,
        do: {:cont, taken <> grapheme},
        else: {:halt, taken}
    end)
  end

  @doc """
  Provides detailed information about the image.

  This corresponds to the `mogrify -verbose` output which is similar to `identify`.
  It does NOT correspond to `identify -verbose` which prints out much more information.
  """
  def verbose(image) do
    Map.merge(image, identify(image.path))
  end

  @doc """
  Provides "identify" information about an image.
  """
  def identify(file_path) do
    # The default output starts with the file name, which is hard to tell apart from the format and size.
    args = ["-format", "%m %w %h\n", path_argument(file_path)]
    {output, 0} = cmd_identify(args, stderr_to_stdout: false)

    [first_frame | _] = frames = String.split(output, "\n", trim: true)
    [format, width, height] = String.split(first_frame)
    frame_count = length(frames)

    %{
      format: String.downcase(format),
      width: String.to_integer(width),
      height: String.to_integer(height),
      animated: frame_count > 1,
      frame_count: frame_count
    }
  end

  @doc """
  Provides "identify" information about an image with raw access attribute.
  Example: identify(file_path, format: "'%[orientation]'")
  """
  def identify(file_path, format: option) do
    args = ["-format"] ++ [option] ++ [path_argument(file_path)]
    {output, 0} = cmd_identify(args, stderr_to_stdout: false)
    output |> String.replace("'", "")
  end

  @doc """
  Converts the image to the image format you specify.
  """
  def format(image, format) do
    downcase_format = String.downcase(format)
    ext = ".#{downcase_format}"
    rootname = Path.rootname(image.path, image.ext)

    %{
      image
      | operations: image.operations ++ [format: format],
        dirty:
          %{path: "#{rootname}#{ext}", format: downcase_format, ext: ext}
          |> Enum.into(image.dirty)
    }
  end

  @doc """
  Resizes the image with provided geometry.
  """
  def resize(image, params) do
    %{image | operations: image.operations ++ [resize: params]}
  end

  @doc """
  Changes quality of the image to desired quality.
  """
  def quality(image, params) do
    %{image | operations: image.operations ++ [quality: params]}
  end

  @doc """
  Sets a pixel cache resource limit.

  `save/2` applies the limit before it reads the image, wherever `limit/3` is called in the pipeline.
  """
  def limit(image, type, value) do
    %{image | operations: image.operations ++ [limit: {type, value}]}
  end

  @doc """
  Sets a pixel cache resource limit, in the form of a space-separated string (e.g. `"memory 30mb"`).

  `save/2` applies the limit before it reads the image, wherever `limit/2` is called in the pipeline.
  """
  def limit(image, params) do
    %{image | operations: image.operations ++ [limit: params]}
  end

  @doc """
  Extends the image to the specified dimensions.
  """
  def extent(image, params) do
    %{image | operations: image.operations ++ [extent: params]}
  end

  @doc """
  Sets the gravity of the image.
  """
  def gravity(image, params) do
    %{image | operations: image.operations ++ [gravity: params]}
  end

  @doc """
  Resize the image to fit within the specified dimensions while retaining
  the original aspect ratio.

  Will only resize the image if it is larger than the specified dimensions. The
  resulting image may be shorter or narrower than specified in the smaller
  dimension but will not be larger than the specified values.
  """
  def resize_to_limit(image, params) do
    resize(image, "#{params}>")
  end

  @doc """
  Resize the image to fit within the specified dimensions while retaining
  the aspect ratio of the original image.

  If necessary, crop the image in the larger dimension.
  """
  def resize_to_fill(image, params) do
    [_, width, height] = Regex.run(~r/(\d+)x(\d+)/, params)
    image = Mogrify.verbose(image)
    {width, _} = Float.parse(width)
    {height, _} = Float.parse(height)
    cols = image.width
    rows = image.height

    if width != cols || height != rows do
      # .to_f
      scale_x = width / cols
      # .to_f
      scale_y = height / rows
      larger_scale = max(scale_x, scale_y)
      cols = (larger_scale * (cols + 0.5)) |> Float.round()
      rows = (larger_scale * (rows + 0.5)) |> Float.round()
      image = resize(image, if(scale_x >= scale_y, do: "#{cols}", else: "x#{rows}"))

      if width != cols || height != rows do
        extent(image, params)
      else
        image
      end
    else
      image
    end
  end

  def auto_orient(image) do
    %{image | operations: image.operations ++ ["auto-orient": nil]}
  end

  def canvas(image, color) do
    custom(image, "canvas", color)
  end

  def add_option(image, option) do
    validate_option!(option)
    custom(image, option.name, option.argument)
  end

  def custom(image, action, options \\ nil) do
    %{image | operations: image.operations ++ [{action, options}]}
  end

  def image_operator(image, operator) do
    %{image | operations: image.operations ++ [{:image_operator, operator}]}
  end

  defp valid_option?(%Option{require_arg: true, argument: nil}), do: false
  defp valid_option?(_), do: true

  defp validate_option!(%Option{name: name} = option) do
    if valid_option?(option) do
      option
    else
      [prefix, leading] = extract_prefix_and_leading(name)
      option_name = name |> String.replace_leading(leading, "") |> String.replace("-", "_")

      raise ArgumentError,
        message:
          "the option #{option_name} need arguments. Be sure to pass arguments to option_#{prefix}#{option_name}(arg)"
    end
  end

  defp extract_prefix_and_leading(name) do
    if String.contains?(name, "+") do
      ["plus_", "+"]
    else
      ["", "-"]
    end
  end

  defp cmd_magick(tool, args, opts) do
    {command, additional_args} = command_options(tool)
    System.cmd(command, additional_args ++ args, opts)
  rescue
    e in [ErlangError] ->
      if e.original == :enoent do
        raise "missing prerequisite: '#{tool}'"
      else
        reraise e, __STACKTRACE__
      end
  end

  defp cmd_mogrify(args, opts), do: cmd_magick(:mogrify, args, opts)

  defp cmd_identify(args, opts), do: cmd_magick(:identify, args, opts)

  @doc false
  def cmd_convert(args, opts), do: cmd_magick(:convert, args, opts)

  defp create_folder_if_doesnt_exist!(path) do
    path |> Path.dirname() |> File.mkdir_p!()
  end

  defp command_options(command) do
    config = Application.get_env(:mogrify, :"#{command}_command", [])
    path = Keyword.get(config, :path)
    args = Keyword.get(config, :args, [])

    if path do
      {path, args}
    else
      default_command(command)
    end
  end

  defp default_command(command) do
    case :os.type() do
      {:win32, _} -> {"magick", ["#{command}"]}
      _ -> {"#{command}", []}
    end
  end
end
