import { useEffect, useMemo, useState } from 'react'
import studyTrackLogo from './assets/studytrack-logo.png'

type IconProps = { size?: number; className?: string }

const Icon = ({ name, size = 18, className = '' }: IconProps & { name: string }) => {
  const paths: Record<string, React.ReactNode> = {
    home: <><path d="M3 10.5 12 3l9 7.5"/><path d="M5 9.5V21h14V9.5M9 21v-7h6v7"/></>,
    chart: <><path d="M4 19V9m6 10V5m6 14v-7m5 7H2"/></>,
    settings: <><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .34 1.88l.06.06-2.83 2.83-.06-.06A1.7 1.7 0 0 0 15 19.4a1.7 1.7 0 0 0-1 .6 1.7 1.7 0 0 0-.4 1V21H9.6v-.08A1.7 1.7 0 0 0 8.5 19.4a1.7 1.7 0 0 0-1.88.34l-.06.06-2.83-2.83.06-.06A1.7 1.7 0 0 0 4.1 15a1.7 1.7 0 0 0-.6-1 1.7 1.7 0 0 0-1-.4H2.4V9.6h.08A1.7 1.7 0 0 0 4.1 8.5a1.7 1.7 0 0 0-.34-1.88l-.06-.06 2.83-2.83.06.06A1.7 1.7 0 0 0 8.5 4.1a1.7 1.7 0 0 0 1-.6 1.7 1.7 0 0 0 .4-1V2.4h4v.08A1.7 1.7 0 0 0 15 4.1a1.7 1.7 0 0 0 1.88-.34l.06-.06 2.83 2.83-.06.06A1.7 1.7 0 0 0 19.4 8.5c.15.38.37.72.65 1 .3.25.65.4 1.04.4h.08v4h-.08c-.4.02-.76.16-1.04.4-.28.28-.5.62-.65 1Z"/></>,
    spark: <><path d="m12 3 .9 3.1a6.8 6.8 0 0 0 4.6 4.6l3.1.9-3.1.9a6.8 6.8 0 0 0-4.6 4.6L12 20.2l-.9-3.1a6.8 6.8 0 0 0-4.6-4.6l-3.1-.9 3.1-.9a6.8 6.8 0 0 0 4.6-4.6L12 3Z"/></>,
    clock: <><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></>,
    play: <path d="m9 7 8 5-8 5V7Z"/>,
    pause: <><path d="M9 8v8m6-8v8"/></>,
    plus: <path d="M12 5v14M5 12h14"/>,
    arrow: <path d="m9 18 6-6-6-6"/>,
    check: <path d="m5 12 4 4L19 6"/>,
    chevron: <path d="m9 6 6 6-6 6"/>,
    calendar: <><rect x="3" y="5" width="18" height="16" rx="2"/><path d="M16 3v4M8 3v4M3 10h18"/></>,
    bolt: <path d="m13 2-8 12h7l-1 8 8-12h-7l1-8Z"/>,
    menu: <path d="M4 7h16M4 12h16M4 17h16"/>,
    x: <path d="M6 6l12 12M18 6 6 18"/>,
  }
  return <svg className={className} width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{paths[name]}</svg>
}

const courses = [
  { name: 'Linear Algebra', short: 'LA', color: '#E85D6A', meta: 'PS4 · 3 days' },
  { name: 'Organic Chemistry', short: 'OC', color: '#19A7CE', meta: 'Lab 5 · 5 days' },
  { name: 'Software Project', short: 'SP', color: '#4664D9', meta: 'No deadline' },
  { name: 'History of Architecture', short: 'HA', color: '#F4C95D', meta: 'Final · 18 days' },
]

const initialPlan = [
  {
    course: 'Linear Algebra', color: '#E85D6A', agreed: 60, done: 45,
    items: [
      { id: 1, label: 'PS4 Determinants Q1–6', meta: 'Due Wed · Moodle PS4', complete: false },
      { id: 2, label: '2.1 Determinants in-text questions', meta: 'Textbook §2.1', complete: true },
    ],
  },
  {
    course: 'Organic Chemistry', color: '#19A7CE', agreed: 60, done: 12,
    items: [{ id: 3, label: 'Lab report 5: results section and table', meta: 'Done means figures labelled + table complete', complete: false }],
  },
  {
    course: 'Software Project', color: '#4664D9', agreed: 30, done: 20,
    items: [{ id: 4, label: 'Login flow merged to main, tests passing', meta: 'GitHub issue #42', complete: false }],
  },
  {
    course: 'History of Architecture', color: '#F4C95D', agreed: 20, done: 0,
    items: [{ id: 5, label: 'Time only', meta: 'Start with Ch. 4 plates', complete: false, timeOnly: true }],
  },
]

const weekly = [
  { day: 'Mon', total: 142, bars: [55, 38, 32, 17] },
  { day: 'Tue', total: 108, bars: [42, 27, 22, 17] },
  { day: 'Wed', total: 165, bars: [60, 51, 34, 20] },
  { day: 'Thu', total: 96, bars: [35, 24, 25, 12] },
  { day: 'Fri', total: 171, bars: [63, 58, 30, 20] },
  { day: 'Sat', total: 0, bars: [0, 0, 0, 0], rest: true },
  { day: 'Sun', total: 77, bars: [45, 12, 20, 0], today: true },
]

function formatTimer(seconds: number) {
  const minutes = Math.floor(seconds / 60)
  const secs = seconds % 60
  return `${String(minutes).padStart(2, '0')}:${String(secs).padStart(2, '0')}`
}

export default function App() {
  const [timerRunning, setTimerRunning] = useState(true)
  const [timerSeconds, setTimerSeconds] = useState(12 * 60 + 18)
  const [selectedCourse, setSelectedCourse] = useState('Organic Chemistry')
  const [plan, setPlan] = useState(initialPlan)
  const [mobileNav, setMobileNav] = useState(false)
  const [toast, setToast] = useState('')
  const [agentOpen, setAgentOpen] = useState(false)

  useEffect(() => {
    if (!timerRunning) return
    const tick = window.setInterval(() => setTimerSeconds((s) => s + 1), 1000)
    return () => window.clearInterval(tick)
  }, [timerRunning])

  useEffect(() => {
    if (!toast) return
    const timeout = window.setTimeout(() => setToast(''), 2600)
    return () => window.clearTimeout(timeout)
  }, [toast])

  const selected = useMemo(() => courses.find((course) => course.name === selectedCourse)!, [selectedCourse])

  const toggleItem = (id: number) => {
    setPlan((current) => current.map((row) => ({
      ...row,
      items: row.items.map((item) => item.id === id ? { ...item, complete: !item.complete } : item),
    })))
  }

  const stopTimer = () => {
    setTimerRunning((running) => !running)
    setToast(timerRunning ? 'Session paused. Your time is saved.' : `Timer resumed for ${selectedCourse}.`)
  }

  return (
    <div className="app-shell">
      <aside className={`sidebar ${mobileNav ? 'sidebar-open' : ''}`}>
        <div className="brand">
          <img className="brand-image" src={studyTrackLogo} alt="StudyTrack" />
          <button className="close-nav" onClick={() => setMobileNav(false)} aria-label="Close navigation"><Icon name="x" /></button>
        </div>

        <nav className="main-nav" aria-label="Main navigation">
          <a className="nav-link active" href="#"><Icon name="home" />Today</a>
          <a className="nav-link" href="#week"><Icon name="chart" />Review</a>
          <a className="nav-link" href="#settings"><Icon name="settings" />Settings</a>
        </nav>

        <div className="sidebar-label">Courses</div>
        <div className="course-nav">
          {courses.map((course) => (
            <button key={course.name} className="course-nav-item" onClick={() => setToast(`${course.name} course page is ready to explore.`)}>
              <span className="course-dot" style={{ background: course.color }} />
              <span className="course-nav-copy"><strong>{course.name}</strong><small>{course.meta}</small></span>
              <Icon name="chevron" size={15} />
            </button>
          ))}
        </div>

        <div className="sidebar-bottom">
          <button className="agent-button" onClick={() => setAgentOpen(true)}>
            <span className="agent-icon"><Icon name="spark" size={17} /></span>
            <span><strong>Ask StudyTrack</strong><small>Plan, reflect, adjust</small></span>
            <span className="key">⌘ K</span>
          </button>
          <div className="profile">
            <span className="avatar">AM</span>
            <span><strong>Alex Morgan</strong><small>Spring term</small></span>
            <button aria-label="Profile options">•••</button>
          </div>
        </div>
      </aside>

      {mobileNav && <button className="nav-scrim" aria-label="Close navigation" onClick={() => setMobileNav(false)} />}

      <main>
        <header className="topbar">
          <button className="mobile-menu" onClick={() => setMobileNav(true)} aria-label="Open navigation"><Icon name="menu" /></button>
          <div className="date-nav">
            <button aria-label="Previous day">‹</button>
            <div>
              <span className="eyebrow">Today</span>
              <strong>Sunday, March 9</strong>
            </div>
            <button aria-label="Next day" disabled>›</button>
          </div>
          <div className="top-actions">
            <button className="outline-button" onClick={() => setToast('Check-in opened for tonight.')}><Icon name="calendar" size={16} /> Evening check-in</button>
            <button className="primary-button" onClick={() => setAgentOpen(true)}><Icon name="spark" size={16} /> Re-plan today</button>
          </div>
        </header>

        <div className="dashboard">
          <section className="day-focus">
            <div className="greeting">
              <p className="eyebrow accent">Sunday · Week 7</p>
              <h1>Good afternoon, Alex.</h1>
              <p>You’re 45% through today’s plan. Keep the next step small and concrete.</p>
            </div>

            <div className={`day-ring-wrap ${timerRunning ? 'is-running' : ''}`}>
              <svg className="day-ring" viewBox="0 0 220 220" aria-label="45 percent of today's plan complete">
                <circle className="ring-base" cx="110" cy="110" r="91" />
                <circle className="ring-section" cx="110" cy="110" r="91" pathLength="100" stroke="#E85D6A" strokeDasharray="26.47 73.53" strokeDashoffset="0" />
                <circle className="ring-section" cx="110" cy="110" r="91" pathLength="100" stroke="#19A7CE" strokeDasharray="7.06 92.94" strokeDashoffset="-26.47" />
                <circle className="ring-section" cx="110" cy="110" r="91" pathLength="100" stroke="#4664D9" strokeDasharray="11.76 88.24" strokeDashoffset="-33.53" />
              </svg>
              <div className="ring-center">
                <span className="ring-status">{timerRunning ? 'Studying now' : 'Ready when you are'}</span>
                <strong>{timerRunning ? formatTimer(timerSeconds) : '1 h 17'}</strong>
                <select className="ring-course-select" value={selectedCourse} onChange={(event) => setSelectedCourse(event.target.value)} aria-label="Timer course">
                  {courses.map((course) => <option key={course.name}>{course.name}</option>)}
                </select>
                <button className="ring-control" onClick={stopTimer} aria-label={timerRunning ? 'Pause timer' : 'Resume timer'} style={{ background: selected.color }}>
                  <Icon name={timerRunning ? 'pause' : 'play'} size={20} />
                  {timerRunning ? 'Pause' : 'Resume'}
                </button>
              </div>
            </div>

            <div className="hero-focus">
              <div className="hero-focus-head">
                <div><p className="eyebrow">Daily plan</p><h2>Today’s focus</h2></div>
                <button className="icon-button" onClick={() => setToast('Ready to add a concrete item.')} aria-label="Add focus item"><Icon name="plus" size={16} /></button>
              </div>
              <div className="hero-focus-list">
                {plan.map((row) => {
                  const active = timerRunning && row.course === selectedCourse
                  return (
                    <article className={`hero-focus-course ${active ? 'active' : ''}`} key={row.course}>
                      <div className="hero-focus-course-head">
                        <span>{row.course.split(' ').map((word) => word[0]).join('')}</span>
                        <h3>{row.course}</h3>
                        {active && <b>Now</b>}
                      </div>
                      <div className="hero-focus-tasks">
                        {row.items.map((item) => (
                          <button key={item.id} className={`task ${item.complete ? 'complete' : ''} ${item.timeOnly ? 'time-only' : ''}`} onClick={() => !item.timeOnly && toggleItem(item.id)}>
                            <span className="checkbox">{item.complete && <Icon name="check" size={13} />}</span>
                            <strong>{item.label}</strong>
                          </button>
                        ))}
                      </div>
                    </article>
                  )
                })}
              </div>
            </div>

            <div className="hero-week" id="week">
              <div className="hero-week-head">
                <p className="eyebrow">This week</p>
                <h2>Your study rhythm</h2>
                <p>12 h 42 min across five focused days.</p>
                <button className="text-button">Open full review <Icon name="arrow" size={15} /></button>
              </div>
              <div className="week-chart">
                {weekly.map((day) => (
                  <button className={`day-column ${day.today ? 'today' : ''}`} key={day.day}>
                    <span className="day-total">{day.rest ? 'Rest' : day.total ? `${Math.floor(day.total / 60)}h ${day.total % 60}m` : '—'}</span>
                    <span className="bar-stack" style={{ height: day.total ? `${Math.max(20, day.total / 1.45)}px` : '4px' }}>
                      {day.bars.map((amount, i) => amount > 0 && <i key={i} title={`${courses[i].name} · ${amount} min`} style={{ flex: amount, background: courses[i].color }} />)}
                    </span>
                    <strong>{day.day}</strong>
                  </button>
                ))}
              </div>
            </div>
          </section>

          <div className="content-grid">
            <aside className="right-column">
              <section className="now-card">
                <span className="now-icon"><Icon name="bolt" size={19} /></span>
                <div><p className="eyebrow">Need a nudge?</p><h3>What should I do now?</h3><p>Get one concrete suggestion based on your time and priorities.</p></div>
                <button onClick={() => setToast('Next: spend 30 minutes finishing the Lab 5 results table.')}>Choose for me <Icon name="arrow" size={15} /></button>
              </section>

              <section className="score-card" aria-labelledby="self-evaluation-title">
                <div className="score-card-head">
                  <div>
                    <p className="eyebrow">Last 7 days</p>
                    <h2 id="self-evaluation-title">Self-evaluations</h2>
                  </div>
                  <strong>3.4 <span>avg</span></strong>
                </div>
                <div className="score-blocks">
                  {[
                    ['M', '4'],
                    ['T', '3'],
                    ['W', '4'],
                    ['T', '2'],
                    ['F', '4'],
                    ['S', '–'],
                    ['S', '·'],
                  ].map(([day, value], index) => (
                    <button
                      key={`${day}-${index}`}
                      className={value === '–' ? 'rest' : value === '·' ? 'open' : ''}
                      onClick={() => setToast(value === '·' ? 'Tonight’s self-evaluation is ready.' : `${day} self-evaluation: ${value === '–' ? 'rest day' : `${value} out of 5`}.`)}
                      aria-label={`${day}: ${value === '–' ? 'rest day' : value === '·' ? 'not evaluated yet' : `${value} out of 5`}`}
                    >
                      <b>{value}</b>
                      <span>{day}</span>
                    </button>
                  ))}
                </div>
                <button className="score-action" onClick={() => setToast('Tonight’s reflection is ready.')}>Reflect on today <Icon name="arrow" size={14} /></button>
              </section>

              <section className="upcoming-panel">
                <div className="upcoming-heading">
                  <div><p className="eyebrow">Commitments</p><h2>Coming up</h2></div>
                  <div>
                    <button className="text-button">View all <Icon name="arrow" size={15} /></button>
                    <button className="icon-button" aria-label="Add commitment"><Icon name="plus" size={17} /></button>
                  </div>
                </div>
                <div className="upcoming-stream">
                  <article className="past-due">
                    <span className="date-badge overdue"><strong>MAR</strong><b>7</b></span>
                    <div><small>Needs an answer</small><strong>Did you hand in PS3?</strong><span>
                      <button onClick={() => setToast('PS3 marked submitted.')}>Submitted</button>
                      <button onClick={() => setToast('PS3 marked missed.')}>Missed</button>
                      <button onClick={() => setToast('PS3 left as unknown.')}>Not sure</button>
                    </span></div>
                  </article>
                  <div className="commitment-list">
                    {[
                      ['12', 'PS4 Determinants', 'Linear Algebra', '3 days', '#E85D6A'],
                      ['14', 'Lab report 5', 'Organic Chemistry', '5 days', '#19A7CE'],
                      ['19', 'Midterm · 2 of 6 sets accepted', 'Linear Algebra', '10 days', '#E85D6A'],
                      ['27', 'Final exam', 'History of Architecture', '18 days', '#F4C95D'],
                    ].map(([date, title, course, days, color]) => (
                      <button className="commitment" key={title}>
                        <span className="date-badge"><strong>MAR</strong><b>{date}</b></span>
                        <span className="commitment-copy"><strong>{title}</strong><small><i style={{ background: color }} />{course}</small></span>
                        <span className="countdown">{days}</span>
                      </button>
                    ))}
                  </div>
                </div>
              </section>
            </aside>
          </div>
        </div>
      </main>

      {agentOpen && (
        <div className="agent-overlay" role="dialog" aria-modal="true" aria-label="Ask StudyTrack">
          <button className="agent-scrim" onClick={() => setAgentOpen(false)} aria-label="Close agent" />
          <section className="agent-drawer">
            <div className="agent-head">
              <span className="agent-icon"><Icon name="spark" /></span>
              <div><p className="eyebrow">StudyTrack agent</p><h2>How can I help?</h2></div>
              <button className="icon-button" onClick={() => setAgentOpen(false)} aria-label="Close agent"><Icon name="x" /></button>
            </div>
            <div className="agent-context">Looking at <strong>Today · Sunday, March 9</strong></div>
            <div className="agent-message">
              You have 1 h 33 min left in today’s plan. Organic Chemistry is furthest behind and its lab report is due in 5 days.
            </div>
            <div className="suggestion-chips">
              <button>Re-plan the rest of today</button>
              <button>What should I do next?</button>
              <button>Plan a lighter Monday</button>
            </div>
            <form className="agent-input" onSubmit={(e) => { e.preventDefault(); setToast('Message sent to StudyTrack.'); setAgentOpen(false) }}>
              <input placeholder="Ask about your plan or record…" autoFocus />
              <button aria-label="Send"><Icon name="arrow" /></button>
            </form>
            <small className="agent-note">Changes are always shown and can be undone.</small>
          </section>
        </div>
      )}

      {toast && <div className="toast"><Icon name="check" size={16} />{toast}</div>}
    </div>
  )
}
