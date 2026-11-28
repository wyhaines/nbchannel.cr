# nbchannel

![NBChannel.cr CI](https://img.shields.io/github/actions/workflow/status/wyhaines/nbchannel.cr/ci.yml?branch=main&style=for-the-badge&logo=GitHub)
[![GitHub release](https://img.shields.io/github/release/wyhaines/nbchannel.cr.svg?style=for-the-badge)](https://github.com/wyhaines/nbchannel.cr/releases)
![GitHub commits since latest release (by SemVer)](https://img.shields.io/github/commits-since/wyhaines/nbchannel.cr/latest?style=for-the-badge)

This is a subclass of the standard Crystal Channel to make it into a non-blocking Channel implementation. The normal Crystal Channel blocks on receive, and on send if the channel the channel has no buffer, or if the fixed-size buffer is full. This non-blocking channel implementation makes it possible to send and receive messages asynchronously, with no blocking on either receive or send.

## Installation

Requires Crystal 1.0.0 or newer.

1. Add the dependency to your `shard.yml`:

   ```yaml
   dependencies:
     nbchannel:
       github: wyhaines/nbchannel.cr
   ```

2. Run `shards install`

## Usage

```crystal
require "nbchannel"
```

An instance of `NBChannel` is created in almost exactly the same way as standard Crystal `Channel`. The only difference is that an `NBChannel` has infinite capacity, so there is no capacity argument to `#new`.

```crystal
channel = NBChannel(String).new
```

Once created, any fiber can `#send` to an `NBChannel` without blocking. In a multi-threaded program, using execution contexts or `-Dpreview_mt`, that includes fibers running on other threads.

```crystal
channel.send("I am a message.")
```

Messages can be received from a channel in a blocking or a nonblocking manner.

```crystal
channel = NBChannel(String).new
spawn channel.send("I am a message.")
msg = channel.receive # This will block until a message is sent.
```

```crystal
channel = NBChannel(String).new
spawn do
  x = rand.seconds * 1.0
  puts "sleeping #{x}"
  sleep x
  channel.send("Gotcha!")
end

y = rand.seconds
puts "waiting #{y}"
sleep y

puts channel.receive? || "You escaped the trap!"
```

`#receive?` returns `nil` both when the channel is empty and when it is closed and drained. To tell the two apart, check `#closed?` *before* polling. Once it returns `true`, nothing new can be sent, so a `nil` from a following `#receive?` means the channel is drained. Checking `#closed?` after a `nil` poll can miss a message that was sent just before the close:

```crystal
loop do
  closed = channel.closed?
  if msg = channel.receive?
    handle(msg)
  elsif closed
    break # closed and drained
  else
    Fiber.yield # empty for now
  end
end
```

For the same reason, avoid nilable message types: a buffered `nil` can't be told apart from an empty channel.

Everything other than `#receive?` behaves like a standard `Channel`:

- `#receive` blocks until a message arrives, and raises `Channel::ClosedError` once the channel is closed and drained.
- `#close` stops new sends. Messages already buffered can still be received, in order.
- `NBChannel` works with `select`, `Channel.receive_first`, and `Channel.send_first`. Inside `select`, `when channel.receive?` follows the standard `select` rules: it waits unless another branch is ready or the `select` has an `else`.

The buffer grows as needed, up to `NBChannel::MAX_BUFFERED` (2³⁰) messages. That is the most a `Deque` can hold. If a channel ever reaches that limit, `#send` waits for a receiver to make room, like a full buffered `Channel`.

## Contributing

1. Fork it (<https://github.com/wyhaines/nbchannel.cr/fork>)
2. Create your feature branch (`git checkout -b my-new-feature`)
3. Commit your changes (`git commit -am 'Add some feature'`)
4. Push to the branch (`git push origin my-new-feature`)
5. Create a new Pull Request

## Contributors

- [Kirk Haines](https://github.com/wyhaines) - creator and maintainer

![GitHub code size in bytes](https://img.shields.io/github/languages/code-size/wyhaines/nbchannel.cr?style=for-the-badge)
![GitHub issues](https://img.shields.io/github/issues/wyhaines/nbchannel.cr?style=for-the-badge)
