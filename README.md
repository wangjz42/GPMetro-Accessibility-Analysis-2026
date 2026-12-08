# How Far Can the Bus Take You? Job Access on Greater Portland Metro

### [View the live interactive map →](https://wangjz42.github.io/GPMetro-Accessibility-Analysis-2026/)

## The story

For someone without a car, where you live decides what work you can get to. A bus line on the map doesn't tell you much on its own: what matters is how many jobs you can actually reach, in a reasonable amount of time, from your front door, and whether that's still true when you need to leave for work.

This project asks that question for every populated neighborhood in **Cumberland and Sagadahoc Counties, Maine**, served by **Greater Portland Metro (GP Metro)**. It sets out to show:

- **Who is well connected.** How many jobs residents of each census block can reach by walking and riding the bus on a typical weekday.
- **How access changes through the day.** A slider steps through Monday departures every half hour from 5 AM to 11 PM, so you can watch the reachable job market grow during peak service and shrink as service thins out in the evening.
- **Where the bus doesn't help at all.** Places where walking is the only option, because no GP Metro service is within reach, are faded out, so gaps in the network stand out as clearly as its strengths.

The aim is to make transit access something people can see and compare, block by block and hour by hour, rather than an abstract route map.

## How to read the map

- **Color** shows how many jobs a block's residents can reach by walking and taking the bus. Darker means more jobs.
- **Faded blocks** have no useful GP Metro service. Their color reflects jobs within walking distance only, which stays the same all day.
- **Grey areas** are either uninhabited or have no jobs reachable at any time of day.
- **Faint lines** are GP Metro bus routes. Rivers and lakes are shown for orientation.
- **Click any block** to see its exact number of reachable jobs at the selected time, how much the bus adds compared with walking alone, and how its access rises and falls over the whole day.
- **Press play** to animate the day.

## How "reachable jobs" is measured

Not every job is equally reachable. A job 20 minutes away counts fully, one 45 minutes away counts as half a job, and jobs more than an hour away count for very little. This gradual weighting (a logistic decay) reflects how people actually weigh commute times, instead of drawing a hard cutoff where a job 44 minutes away counts and one 46 minutes away doesn't.

Each time on the slider shows typical access for someone leaving during that half hour, including time spent walking to the stop and waiting for the bus, so the results reflect real schedules rather than a lucky connection.

## Data

- **Transit schedules:** Greater Portland Metro GTFS feed (fall 2026 weekday service)
- **Jobs:** U.S. Census Bureau, LEHD Origin-Destination Employment Statistics (LODES), Workplace Area Characteristics, 2023
- **Residents and boundaries:** U.S. Census Bureau, 2020 census blocks (TIGER/Line)
- **Streets and walking paths:** OpenStreetMap contributors
- **Water features:** U.S. Census Bureau TIGER/Line
- **Travel time routing:** [r5r](https://ipeagit.github.io/r5r/)

## Limitations

- Only **GP Metro** service is included. Other local services, such as Bath's city bus, are not part of this feed, so some areas (Bath especially) appear to have no transit access even though other options exist.
- Only jobs located **within Cumberland and Sagadahoc Counties** are counted.
- Job counts are the most recent available (2023) and may not reflect current employment.
- Results describe a typical school-day Monday schedule; weekends, holidays and service changes will differ.

---

*Created by Jingze Wang for a data visualization course, Semester 3.*
