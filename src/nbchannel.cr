# A `Channel` with an unbounded buffer: `#send` never waits for a receiver or
# for buffer space (up to `MAX_BUFFERED` buffered values), and `#receive?`
# never blocks.
#
# Everything except `#receive?` is inherited from `Channel`, including blocking
# `#receive`, `#close`, iteration and `select`. NBChannel only changes the
# buffer: it is always present and has (practically) no capacity limit, so the
# stock send path always has room to append.
#
# ```
# channel = NBChannel(String).new
# channel.send "a" # returns immediately, even with no receiver
# channel.receive? # => "a"
# channel.receive? # => nil (empty; does not block)
# ```
class NBChannel(T) < Channel(T)
  VERSION = "1.0.0"

  # The most values the channel will buffer. `Deque` grows by doubling an
  # `Int32` capacity, so it cannot hold more than this. Using it as the inherited
  # channel capacity makes a sender wait, as it would on a full buffered
  # `Channel`, instead of overflowing the deque while the channel lock is held.
  MAX_BUFFERED = 1 << 30

  def initialize
    super(0)
    @capacity = MAX_BUFFERED
    @queue = Deque(T).new
  end

  # Returns the next buffered value, or `nil` right away if there is none.
  #
  # Unlike `Channel#receive?`, this never blocks: `nil` means either that the
  # channel is empty or that it is closed and drained. To tell them apart,
  # check `#closed?` *before* polling: once it is `true` nothing new can be
  # sent, so a `nil` from a following `#receive?` means drained. (Checking it
  # after a `nil` poll can miss a value sent just before the close.) Avoid
  # nilable `T`, since a buffered `nil` looks the same.
  #
  # Inside `select`, `when channel.receive?` keeps the stock `select`
  # behavior: it waits unless another branch is ready or there is an `else`.
  def receive? : T?
    state, value = @lock.sync { receive_internal }
    value.as(T) if state.delivered?
  end
end
