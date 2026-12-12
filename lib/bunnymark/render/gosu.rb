# frozen_string_literal: true

require "gosu"
require "tmpdir"
require_relative "../world"
require_relative "../metrics"
require_relative "png"

module Bunnymark
  module Render
    # Realtime window through Gosu — the optional-dependency renderer.
    #
    # The sim core is renderer-agnostic: this just consumes the same
    # [[worker_id, flat_data, start], ...] snapshots the other renderers
    # get, and draws them as bitmaps. Sprites default to shaded circles
    # generated with the pure-Ruby PNG writer (no image assets in the repo).
    module Gosu
      SPRITE_PX = 64

      def self.available?
        return @available unless @available.nil?

        @available = begin
          require "gosu"
          true
        rescue LoadError
          false
        end
      end

      # One generated sprite PNG per palette color, cached on disk.
      def self.default_sprite_paths
        World::PALETTE.map do |rgb|
          path = File.join(Dir.tmpdir, "bunnymark-sprite-#{rgb.join("-")}.png")
          File.binwrite(path, Png.sprite(rgb, size: SPRITE_PX)) unless File.exist?(path)
          path
        end
      end
    end

    # The Gosu::Window subclass. All sim state arrives via the constructor /
    # accessors so the CLI can rebuild the world live (+/- keys).
    class BunnyWindow < ::Gosu::Window
      BG = 0xFF101018

      attr_accessor :world, :strategy, :images
      attr_writer :on_count_change

      def initialize(world:, strategy:, images:, fps: 60, max_frames: nil, bank: nil)
        super(world.width.to_i, world.height.to_i, false)
        # Update once per presented frame instead of Gosu's default 60 Hz.
        # At 60 Hz the sim advances 60 times/s while a high-refresh display
        # draws faster, which reads as judder; the display is the real cadence.
        self.update_interval = 0
        @bank = bank
        self.caption = "bunnymark — plain Ruby + Ractors  [q quit · space pause · +/- count]"
        @world = world
        @strategy = strategy
        @images = images
        @budget_ms = 1000.0 / fps
        @max_frames = max_frames
        @paused = false
        @frames = 0
        @last = now_s
        @snapshots = []
        @sim_stats = Metrics.new
        @draw_stats = Metrics.new
        @frame_stats = Metrics.new
        @last_draw_start = nil
        @font = ::Gosu::Font.new(18)
        @key_was = {}
        @on_count_change = nil
      end

      def update
        t = now_s
        dt = t - @last
        @last = t
        dt = 1.0 / 20 if dt > 1.0 / 20 # cap after stalls

        handle_keys

        unless @paused
          t0 = now_s
          @snapshots = @strategy.step!(dt, collect: true)
          @sim_stats.sample(now_s - t0)
        end

        @frames += 1
        close if @max_frames && @frames >= @max_frames
      end

      def draw
        t0 = now_s
        # Start-to-start: the cadence the player actually sees, including
        # draw, HUD and any idle time between presented frames.
        @frame_stats.sample(t0 - @last_draw_start) if @last_draw_start
        @last_draw_start = t0

        draw_rect(0, 0, width, height, BG, 0)
        scale0 = (@world.radius * 2) / Gosu::SPRITE_PX.to_f
        half = @world.radius
        entries = @bank&.custom? ? @bank.entries : nil
        @snapshots.each do |_id, data, start|
          i = 0
          n = data.length
          while i < n
            s = start + i / 4
            if entries
              e = entries[s % entries.size]
              sc = (@world.radius * 2) / e[:size].to_f
              e[:handle].draw(data[i] - half, data[i + 1] - half, 0, sc, sc)
            else
              @images[@world.color_index(s)].draw(data[i] - half, data[i + 1] - half, 0, scale0, scale0)
            end
            i += 4
          end
        end
        @draw_stats.sample(now_s - t0)
        draw_status
      end

      # Restart the rolling window after a live sprite-count change so the
      # HUD does not blend frame times from two different workloads.
      def reset_stats
        @sim_stats = Metrics.new
        @draw_stats = Metrics.new
        @frame_stats = Metrics.new
        @last_draw_start = nil
      end

      private

      def draw_status
        fps = @frame_stats.fps
        over_budget = @frame_stats.p95 * 1000 > @budget_ms
        line1 = format("%d sprites · %s x%d · %.0f fps%s",
                       @world.count, @strategy.class.name.split("::").last.downcase,
                       @strategy.workers, fps, @paused ? " · PAUSED" : "")
        line2 = format("sim %.1f · draw %.1f · frame %.1f ms (p50) · p95 %.1f ms",
                       @sim_stats.p50 * 1000, @draw_stats.p50 * 1000,
                       @frame_stats.p50 * 1000, @frame_stats.p95 * 1000)
        line2 += format(" · over %.0f ms budget", @budget_ms) if over_budget
        @font.draw_text(line1, 10, 8, 10)
        @font.draw_text(line2, 10, 30, 10, 1, 1, over_budget ? 0xffff7777 : 0xffe8e8e8)
      end

      def now_s
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      def edge?(key)
        down = button_down?(key)
        was = @key_was[key]
        @key_was[key] = down
        down && !was
      end

      def handle_keys
        if edge?(::Gosu::KB_Q) || edge?(::Gosu::KB_ESCAPE)
          close
          return
        end
        if edge?(::Gosu::KB_SPACE)
          @paused = !@paused
        end
        if edge?(::Gosu::KB_EQUALS) || edge?(::Gosu::KB_NUMPAD_PLUS)
          @on_count_change&.call(1.2)
        end
        if edge?(::Gosu::KB_MINUS) || edge?(::Gosu::KB_NUMPAD_MINUS)
          @on_count_change&.call(1.0 / 1.2)
        end
      end
    end
  end
end
