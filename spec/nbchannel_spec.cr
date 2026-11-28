require "./spec_helper"

{% if Fiber.has_constant?(:ExecutionContext) %}
  private def with_single_worker(&block : ->) : Nil
    result = Channel(Exception?).new(1)
    Fiber::ExecutionContext::Concurrent.new("nbchannel spec").spawn do
      block.call
      result.send nil
    rescue error
      result.send error
    end

    if failure = result.receive
      raise failure
    end
  end
{% else %}
  private def with_single_worker(&block : ->) : Nil
    block.call
  end
{% end %}

{% if flag?(:preview_mt) && !Fiber.has_constant?(:ExecutionContext) %}
  private def spawn_on_worker(&block : ->)
    spawn(same_thread: true, &block)
  end
{% else %}
  private def spawn_on_worker(&block : ->)
    spawn(&block)
  end
{% end %}

# Spawns onto several threads where the runtime allows it: a Parallel execution
# context, or the worker threads of the legacy -Dpreview_mt scheduler. On
# single-threaded runtimes the fibers are only concurrent.
{% if Fiber.has_constant?(:ExecutionContext) %}
  PARALLEL_CONTEXT = Fiber::ExecutionContext::Parallel.new("nbchannel parallel specs", 4)
  {% if Fiber::ExecutionContext::Parallel.has_method?(:scale_up) %}
    PARALLEL_CONTEXT.scale_up
  {% end %}

  private def spawn_parallel(&block : ->)
    PARALLEL_CONTEXT.spawn(&block)
  end
{% else %}
  private def spawn_parallel(&block : ->)
    spawn(&block)
  end
{% end %}

private def round_trip(channel : Channel(Int32))
  channel.send 17
  channel.send 29
  {channel.receive, channel.receive, channel.receive?}
end

describe NBChannel do
  it "buffers 100,000 sends without a receiver and drains them in FIFO order" do
    channel = NBChannel(Int32).new

    100_000.times { |value| channel.send value }
    100_000.times { |expected| channel.receive.should eq expected }
  end

  it "parks and wakes a blocking receiver for each of 128 sends" do
    with_single_worker do
      channel = NBChannel(Int32).new

      128.times do |expected|
        # The sender gets the worker only after receive parks on the empty channel.
        spawn_on_worker { channel.send expected }
        channel.receive.should eq expected
      end
    end
  end

  it "leaves the channel usable after polling it empty" do
    channel = NBChannel(Int32).new

    channel.receive?.should be_nil
    channel.send 11
    channel.send 22
    channel.receive.should eq 11
    channel.receive?.should eq 22

    channel.send 33
    selected = select
    when value = channel.receive
      value
    end
    selected.should eq 33
    channel.close.should be_true
  end

  it "polls buffered values in FIFO order and returns nil when empty" do
    channel = NBChannel(Int32).new
    [5, 3, 7].each { |value| channel.send value }

    channel.receive?.should eq 5
    channel.receive?.should eq 3
    channel.receive?.should eq 7
    channel.receive?.should be_nil
  end

  it "returns false when polling a buffered false value" do
    channel = NBChannel(Bool).new
    channel.send false

    channel.receive?.should be_false
    channel.receive?.should be_nil
  end

  it "closes once, drains buffered values in FIFO order, and rejects further sends" do
    channel = NBChannel(Int32).new
    [5, 3, 7, 1].each { |value| channel.send value }

    channel.close.should be_true
    channel.close.should be_false
    channel.receive.should eq 5
    channel.receive?.should eq 3
    channel.receive.should eq 7
    channel.receive?.should eq 1
    expect_raises(Channel::ClosedError) { channel.receive }
    channel.receive?.should be_nil
    expect_raises(Channel::ClosedError) { channel.send 9 }
  end

  it "wakes a parked receiver with ClosedError when closed" do
    with_single_worker do
      channel = NBChannel(Int32).new

      spawn_on_worker { channel.close }
      expect_raises(Channel::ClosedError) { channel.receive }
    end
  end

  describe "select" do
    it "takes an immediately ready send branch" do
      channel = NBChannel(Int32).new

      selected = select
      when channel.send(13)
        :sent
      else
        :unavailable
      end
      selected.should eq :sent
      channel.receive.should eq 13
    end

    it "wakes a waiting receive branch when a value is sent" do
      with_single_worker do
        channel = NBChannel(Int32).new

        spawn_on_worker { channel.send 19 }
        selected = select
        when value = channel.receive
          value
        end
        selected.should eq 19
      end
    end

    it "takes else on an empty receive? and receives a buffered value on the next select" do
      channel = NBChannel(Int32).new

      selected = select
      when empty_value = channel.receive?
        empty_value
      else
        :empty
      end
      selected.should eq :empty

      channel.send 23
      buffered = select
      when buffered_value = channel.receive?
        buffered_value
      else
        :empty
      end
      buffered.should eq 23
      channel.receive?.should be_nil
    end

    it "times out on an empty channel and leaves it usable" do
      channel = NBChannel(Int32).new

      selected = select
      when value = channel.receive
        value
      when timeout(1.millisecond)
        :timed_out
      end
      selected.should eq :timed_out

      channel.send 31
      channel.receive.should eq 31
    end

    it "chooses the ready receive branch across two NBChannels" do
      left = NBChannel(Int32).new
      right = NBChannel(Int32).new
      right.send 37

      selected = select
      when left_value = left.receive
        {:left, left_value}
      when right_value = right.receive
        {:right, right_value}
      end
      selected.should eq({:right, 37})
      left.receive?.should be_nil
    end

    it "lets Channel.send_first send to exactly one NBChannel" do
      left = NBChannel(Int32).new
      right = NBChannel(Int32).new

      Channel.send_first(41, left, right)
      [left.receive?, right.receive?].compact.should eq [41]
    end

    it "lets Channel.receive_first take the value from the ready NBChannel" do
      left = NBChannel(Int32).new
      right = NBChannel(Int32).new
      right.send 43

      Channel.receive_first(left, right).should eq 43
      right.receive?.should be_nil
    end
  end

  # Older Crystal versions (e.g. 1.0.0) don't make Channel an Iterator.
  {% if Channel.has_method?(:next) %}
    it "iterates buffered values in FIFO order and stops after close" do
      channel = NBChannel(Int32).new
      [47, 53, 59].each { |value| channel.send value }
      channel.close

      channel.to_a.should eq [47, 53, 59]
      channel.to_a.should be_empty
    end
  {% end %}

  it "buffers sends and receives through a Channel(Int32) parameter" do
    round_trip(NBChannel(Int32).new).should eq({17, 29, nil})
  end

  it "delivers every value exactly once across parallel producers and consumers" do
    channel = NBChannel(Int32).new
    producer_count = 4
    consumer_count = 4
    values_per_producer = 4_000
    start = Channel(Nil).new
    producers_done = Channel(Nil).new(producer_count)
    received = Channel(Array(Int32)).new(consumer_count)

    consumer_count.times do
      spawn_parallel do
        start.receive?
        consumed = [] of Int32

        begin
          loop do
            consumed << channel.receive

            if polled = channel.receive?
              consumed << polled
            else
              Fiber.yield
            end
          end
        rescue Channel::ClosedError
          received.send consumed
        end
      end
    end

    producer_count.times do |producer|
      spawn_parallel do
        start.receive?
        first = producer * values_per_producer + 1
        values_per_producer.times { |offset| channel.send(first + offset) }
        producers_done.send nil
      end
    end

    start.close
    producer_count.times { producers_done.receive }
    channel.close

    all = [] of Int32
    consumer_count.times { all.concat received.receive }
    all.sort.should eq (1..producer_count * values_per_producer).to_a
  end

  {% if Fiber.has_constant?(:ExecutionContext) %}
    it "wakes a receiver from a different execution context" do
      context = Fiber::ExecutionContext::Concurrent.new("nbchannel receiver")
      channel = NBChannel(Int32).new
      receiver_waiting = Channel(Nil).new(1)
      received = Channel(Int32).new(1)

      context.spawn do
        # The signal runs on this same worker after the receiver parks.
        spawn { receiver_waiting.send nil }
        received.send(channel.receive)
      end

      receiver_waiting.receive
      channel.send 61
      received.receive.should eq 61
    end
  {% end %}
end
