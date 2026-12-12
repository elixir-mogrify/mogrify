# Used by "mix format"
[
  # The option table modules under lib/mogrify/options/ are left out so their
  # column-aligned definitions stay as written.
  inputs: [
    "{mix,.formatter}.exs",
    "{config,test}/**/*.{ex,exs}",
    "lib/*.ex",
    "lib/mogrify/*.ex",
    "lib/mogrify/options/helpers.ex"
  ],
  line_length: 120
]
