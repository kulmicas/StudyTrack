require "test_helper"

class ReviewStatusLineTest < ActiveSupport::TestCase
  DATE = Date.new(2026, 11, 30)
  BEHIND = { name: "Organic Chemistry", percent: 30 }.freeze

  def line(date: DATE, **facts)
    ReviewStatusLine.new(ReviewStatusLine::Context.build(date:, **{ history_days: 60 }.merge(facts)))
  end

  test "nothing to review and the first days are neutral" do
    empty = ReviewStatusLine.new(ReviewStatusLine::Context.build(date: DATE))
    assert_equal :no_history, empty.rule
    assert_equal :no_history, empty.detail_rule
    assert_match(/first study day/, empty.detail)

    early = line(history_days: 3, total_minutes: 200, streak: 3)
    assert_equal :first_days, early.rule
    assert_equal :streak, early.detail_rule, "a neutral headline borrows the first earned fact"

    assert_equal :first_week, line(history_days: 9, week_minutes: 600).rule, "nothing to compare with yet"
  end

  test "rules fire in priority order" do
    facts = { best_four_weeks: true, since: "early September", week_minutes: 300, prior_minutes: [ 400, 500, 450, 420 ],
      four_week_average: 442, streak: 4, best_streak: 9, behind_course: BEHIND, week_share: 50 }
    assert_equal :best_four_weeks, line(**facts).rule
    assert_equal :slipping, line(**facts, best_four_weeks: false).rule
    assert_equal :streak, line(**facts, best_four_weeks: false, prior_minutes: [ 400, 300 ]).rule

    back = { week_minutes: 600, prior_minutes: [ 400, 700, 650 ], four_week_average: 583 }
    assert_equal :back_above, line(**back).rule
    assert_equal :behind_course, line(week_minutes: 500, prior_minutes: [ 500 ], behind_course: BEHIND).rule
    assert_equal :week_up, line(week_minutes: 600, prior_minutes: [ 500 ]).rule
    assert_equal :week_down, line(week_minutes: 380, prior_minutes: [ 500 ]).rule
    assert_equal :under_plan, line(week_minutes: 500, prior_minutes: [ 500 ], week_share: 60).rule
    assert_equal :steady, line(week_minutes: 500, prior_minutes: [ 500 ], week_share: 90).rule
  end

  test "slipping needs two falling weeks and a real drop" do
    assert_equal :slipping, line(week_minutes: 400, prior_minutes: [ 450, 500 ]).rule
    assert_not_equal :slipping, line(week_minutes: 440, prior_minutes: [ 450, 500 ]).rule, "under 15% is noise"
    assert_not_equal :slipping, line(week_minutes: 400, prior_minutes: [ 520, 500 ]).rule
  end

  test "the sub-line sets praise next to the reality check" do
    praise = line(streak: 6, best_streak: 6, behind_course: BEHIND, week_minutes: 500, prior_minutes: [ 500 ])
    assert_equal :streak, praise.rule
    assert_equal :positive, praise.tone
    assert_equal :behind_course, praise.detail_rule
    assert_equal :honest, praise.detail_tone
    assert_includes praise.detail, "Organic Chemistry"
    assert_includes praise.detail, "30%"

    honest = line(week_minutes: 400, prior_minutes: [ 450, 500 ], streak: 3)
    assert_equal :slipping, honest.rule
    assert_equal :streak, honest.detail_rule

    alone = line(week_minutes: 600, prior_minutes: [ 500 ])
    assert_equal :week_up, alone.rule
    assert_equal :week_up, alone.detail_rule, "without a contrast the sub-line elaborates the headline"
  end

  test "text uses the facts" do
    assert_match(/6 days/, line(streak: 6, best_streak: 9, prior_minutes: [ 0 ]).headline)
    assert_includes line(streak: 6, best_streak: 6, prior_minutes: [ 0 ]).detail, "longest run in 12 weeks"
    assert_includes line(best_four_weeks: true, since: "early September", prior_minutes: [ 0 ]).headline, "since early September"
    assert_match(/Up 20%|up 20%/, line(week_minutes: 600, prior_minutes: [ 500 ]).headline)
    assert_includes line(week_minutes: 600, prior_minutes: [ 500 ]).detail, "10 h"
    assert_match(/Down 24%|down 24%/, line(week_minutes: 380, prior_minutes: [ 500 ]).headline)
    assert_includes line(week_minutes: 500, prior_minutes: [ 500 ], four_week_average: 510, week_share: 90).detail, "8 h 30 min average"
  end

  test "phrasing is stable within a day and varies across days" do
    facts = { streak: 4, best_streak: 9, prior_minutes: [ 0 ] }
    assert_equal line(**facts).headline, line(**facts).headline

    texts = (0..30).map { |offset| line(date: DATE + offset, **facts).headline }
    assert_operator texts.uniq.size, :>, 1

    every = [ { history_days: nil }, { history_days: 2 }, { best_four_weeks: true, since: "early September", prior_minutes: [ 0 ] },
      { week_minutes: 400, prior_minutes: [ 450, 500 ] }, { streak: 4, prior_minutes: [ 0 ] }, { behind_course: BEHIND, prior_minutes: [ 0 ] },
      { week_minutes: 600, prior_minutes: [ 400, 700 ], four_week_average: 550 }, { week_minutes: 600, prior_minutes: [ 500 ] },
      { week_minutes: 300, prior_minutes: [ 500 ] }, { week_share: 40, prior_minutes: [ 400 ] }, { prior_minutes: [ 400 ] }, {} ]
    (0..6).each do |offset|
      every.each do |facts|
        status = line(date: DATE + offset, **facts)
        assert [ status.headline, status.detail ].none? { |text| text.include?("%{") || text.include?("  ") }, facts.inspect
      end
    end
  end
end
